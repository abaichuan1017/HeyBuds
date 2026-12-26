// SPDX-License-Identifier: GPL-3.0-or-later
import CryptoKit
import Foundation
import Observation
import UserNotifications
import HeyBudsBluetooth
import HeyBudsProtocol

package struct ListeningDay: Codable, Equatable {
    package var seconds: TimeInterval = 0
    private var weightedVolume: Double = 0
    private var volumeSeconds: TimeInterval = 0
    package var percentage: Int? {
        guard volumeSeconds > 0 else { return nil }
        let average = weightedVolume / volumeSeconds
        return (0...1).contains(average) ? Int((100 * average).rounded()) : nil
    }
    mutating func merge(_ day: ListeningDay) {
        seconds += day.seconds
        weightedVolume += day.weightedVolume
        volumeSeconds += day.volumeSeconds
    }
    mutating func add(_ interval: TimeInterval, volume: Float?) {
        seconds += interval
        guard let volume, (0...1).contains(volume) else { return }
        volumeSeconds += interval
        weightedVolume += Double(volume) * interval
    }
}

struct ListeningHistory: Codable {
    var days: [Date: ListeningDay] = [:]
    mutating func prune(now: Date, calendar: Calendar) {
        let today = calendar.startOfDay(for: now)
        guard let cutoff = calendar.date(byAdding: .day, value: -6, to: today) else { return }
        // A saved midnight may fall after today's local midnight following
        // a time-zone change. Keep the original keys to avoid shifting them
        // again every time the user travels.
        days = days.filter { (cutoff...today).contains(calendar.startOfDay(for: $0.key)) }
    }
    func localDays(calendar: Calendar) -> [Date: ListeningDay] {
        var summary: [Date: ListeningDay] = [:]
        for (date, day) in days {
            summary[calendar.startOfDay(for: date), default: ListeningDay()].merge(day)
        }
        return summary
    }
    mutating func append(from: Date, to: Date, volume: Float?, calendar: Calendar) {
        guard to > from else { return }
        prune(now: to, calendar: calendar)
        guard let cutoff = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: to)) else { return }
        var cursor = max(cutoff, from)
        while cursor < to, let day = calendar.dateInterval(of: .day, for: cursor), day.end > cursor {
            let end = min(day.end, to)
            days[day.start, default: ListeningDay()].add(end.timeIntervalSince(cursor), volume: volume)
            cursor = end
        }
    }
}

package struct HealthOptions: Codable, Equatable {
    package var listening = true
    package var breaks = false
    package var interval = 60
    package var highVolume = false
    package var threshold = 80
    package var posture = false
}

@Observable @MainActor package final class HealthCenter {
    typealias Observe = @MainActor (BluetoothAudioRoute, @escaping (Bool, Float?) -> Void) -> @MainActor () -> Void
    @ObservationIgnored private let observe: Observe
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var stopObserving: (@MainActor () -> Void)?
    @ObservationIgnored private var reminder: Task<Void, Never>?
    @ObservationIgnored private var token = UUID()
    @ObservationIgnored private var high = false
    @ObservationIgnored private var lastVolumeAlert: Date?
    @ObservationIgnored var deliver: (String) -> Void = { text in
        let content = UNMutableNotificationContent()
        content.title = "HeyBuds"
        content.body = text
        content.sound = .default
        UNUserNotificationCenter.current().add(.init(identifier: "health.reminder", content: content, trigger: nil))
    }
    @ObservationIgnored private var outputActive = false
    @ObservationIgnored private var bothOut = false
    @ObservationIgnored private var records: [String: ListeningHistory] = [:]
    private var current: String?
    private var route: BluetoothAudioRoute?
    private var history = ListeningHistory()
    private var segment: Date?
    package private(set) var enabled: Bool
    package private(set) var listeningSince: Date?
    package private(set) var volume: Float?
    package private(set) var options = HealthOptions()
    package private(set) var posture: PostureSession?
    package private(set) var denied = false
    package private(set) var historyUnavailable = false
    package var hasRoute: Bool { route != nil }
    package var hasHistory: Bool { !history.days.isEmpty || segment != nil }
    private static let flag = "health.enabled"
    private static let archive = "health.listening.v1"

    init(defaults: UserDefaults, controller: Bool = true, now: @escaping () -> Date = Date.init,
         observe: @escaping Observe) {
        self.defaults = defaults
        self.now = now
        self.observe = observe
        enabled = controller && defaults.bool(forKey: Self.flag)
    }
    func setEnabled(_ on: Bool) {
        guard enabled != on else { return }
        if !on { detach() }
        enabled = on
        defaults.set(on, forKey: Self.flag)
    }
    /// Only exclude time when both sides have a known, non-worn state.
    /// Unknown placement falls back to the current Core Audio stream.
    func updateWear(_ state: DeviceState, t500: Bool) {
        guard enabled, current != nil else { return }
        let out = [BatterySlot.left, .right].allSatisfy { slot in
            guard let value = state.placement[slot] else { return false }
            return t500 ? value == 0 : [1, 4, 5].contains(value)
        }
        guard out != bothOut else { return }
        bothOut = out
        record(active: outputActive && !out, volume: volume)
    }
    func attach(_ candidate: DeviceCandidate?, wear: DeviceState? = nil, t500: Bool = false) {
        guard enabled else { return }
        let key = candidate.map { Data(SHA256.hash(data: Data($0.id.utf8))).base64EncodedString() }
        let next = candidate?.audioConnected == true && candidate?.visibility != .nonAudio ? candidate?.audioRoute : nil
        let changed = key != current || next != route
        if key != current {
            detach()
            guard let key else { return }
            current = key
            options = load(HealthOptions.self, "health.options." + key) ?? HealthOptions()
            let saved = load([String: ListeningHistory].self, Self.archive)
            historyUnavailable = saved == nil && defaults.object(forKey: Self.archive) != nil
            records = saved ?? [:]
            prune()
            history = records[key] ?? ListeningHistory()
        } else if next != route {
            // A switch from stereo to call audio keeps the same control session.
            stopListening()
        }
        if changed { route = next }
        // Core Audio reports the initial stream and volume synchronously.
        if let wear { updateWear(wear, t500: t500) }
        if changed { startListening() }
    }
    private func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
    private func prune() {
        let date = now()
        for key in Array(records.keys) {
            records[key]?.prune(now: date, calendar: .current)
            if records[key]?.days.isEmpty == true { records.removeValue(forKey: key) }
        }
        guard !historyUnavailable else { return }
        if records.isEmpty { defaults.removeObject(forKey: Self.archive) }
        else if let encoded = try? JSONEncoder().encode(records) { defaults.set(encoded, forKey: Self.archive) }
        else { historyUnavailable = true }
    }
    private func detach() {
        endPosture()
        stopListening()
        bothOut = false
        lastVolumeAlert = nil
        route = nil
        current = nil
        denied = false
        history = ListeningHistory()
        records = [:]
        options = HealthOptions()
    }
    package func update(_ change: (inout HealthOptions) -> Void) {
        guard enabled, let current else { return }
        let previous = options
        change(&options)
        defaults.set(try? JSONEncoder().encode(options), forKey: "health.options." + current)
        if !options.posture { endPosture() }
        if options.listening != previous.listening {
            if options.listening { startListening() } else { stopListening() }
        } else if options.listening {
            if previous.interval != options.interval || previous.breaks != options.breaks { scheduleBreak() }
            checkVolume()
        }
    }
    package func setAlert(_ key: WritableKeyPath<HealthOptions, Bool>, enabled on: Bool) async {
        guard enabled, options.listening, current != nil else { return }
        if !on { update { $0[keyPath: key] = false }; return }
        let expected = token
        let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
        guard expected == token, enabled, options.listening else { return }
        denied = !allowed
        if allowed { update { $0[keyPath: key] = true } }
    }
    package func beginPosture(_ device: DeviceSession) async {
        guard enabled, options.posture, current != nil, !Task.isCancelled else { return }
        endPosture()
        posture = device.openPosture()
        await posture?.refresh()
    }
    package func endPosture() {
        posture?.stop()
        posture = nil
    }
    package func clearHistory() {
        history = ListeningHistory()
        if segment != nil { segment = now() }
        records.removeAll()
        defaults.removeObject(forKey: Self.archive)
        historyUnavailable = false
    }
    package func totals(through date: Date) -> [Date: ListeningDay] {
        guard enabled else { return [:] }
        var summary = history
        if let segment { summary.append(from: segment, to: date, volume: volume, calendar: .current) }
        summary.prune(now: date, calendar: .current)
        return summary.localDays(calendar: .current)
    }
    private func startListening() {
        guard enabled, options.listening, let route else { return }
        let expected = token
        stopObserving = observe(route) { [weak self] active, volume in
            guard let self, self.token == expected else { return }
            self.outputActive = active
            self.record(active: active && !self.bothOut, volume: volume)
        }
    }
    private func stopListening() {
        token = UUID()
        stopObserving?()
        stopObserving = nil
        outputActive = false
        record(active: false, volume: nil)
    }
    private func record(active: Bool, volume: Float?) {
        guard (segment != nil) != active || self.volume != volume else { return }
        let date = now()
        if let segment, let current {
            history.append(from: segment, to: date, volume: self.volume, calendar: .current)
            // A drag of the volume slider can deliver dozens of changes.
            // Fold them in memory and commit once when the stream stops.
            if !active {
                records[current] = history
                prune()
            }
        }
        segment = active ? date : nil
        self.volume = volume
        if active != (listeningSince != nil) {
            listeningSince = segment
            scheduleBreak()
        }
        checkVolume()
    }
    private func checkVolume() {
        let over = options.highVolume && segment != nil && (volume ?? 0) * 100 >= Float(options.threshold)
        if over && !high && now().timeIntervalSince(lastVolumeAlert ?? .distantPast) >= 900 {
            lastVolumeAlert = now()
            deliver(L("当前耳机音量达到设定的提醒阈值。","Headphone volume reached your chosen alert level."))
        }
        high = over
    }
    private func scheduleBreak() {
        reminder?.cancel()
        reminder = nil
        guard let listeningSince, options.breaks, [30, 45, 60, 90].contains(options.interval) else { return }
        let period = Double(options.interval) * 60
        let delay = max(0, period - now().timeIntervalSince(listeningSince))
        reminder = Task { [weak self] in
            var remaining = delay
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(remaining), tolerance: .seconds(2)) } catch { return }
                guard let self, !Task.isCancelled, self.listeningSince == listeningSince else { return }
                self.deliver(L("已连续使用耳机一段时间，休息一下吧。","Time for a listening break."))
                remaining = period
            }
        }
    }
}
