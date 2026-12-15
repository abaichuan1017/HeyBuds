// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import HeyBudsProtocol

@MainActor protocol SystemBatterySource:EarbudTransport {
    func snapshot() async throws -> SystemBatterySnapshot
}

/// No private control socket is opened for a model supported only by system
/// battery reports. The subprocess is owned, bounded and never logged or saved.
@MainActor final class SystemBatteryTransport:SystemBatterySource {
    var onEvent:((TransportEvent) -> Void)?
    let label="System Bluetooth"
    private let address:String
    private var active=false
    private var process:Process?
    init(address:String) { self.address=address }
    func open() async throws { try Task.checkCancellation();active=true }
    func send(_ bytes:Data) async throws { throw ProtocolError.unsupported }
    func snapshot() async throws -> SystemBatterySnapshot {
        guard active,process == nil else { throw ProtocolError.disconnected }
        let task=Process(),output=Pipe()
        task.executableURL=URL(fileURLWithPath:"/usr/sbin/system_profiler")
        task.arguments=["SPBluetoothDataType","-json"]
        task.standardOutput=output;task.standardError=FileHandle.nullDevice
        process=task
        defer { if process === task { process=nil } }
        try task.run()
        let reader=Task.detached(priority:.utility) { () -> (Data,Int32) in
            let bytes=output.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit();return (bytes,task.terminationStatus)
        }
        let watchdog=Task {
            do { try await Task.sleep(for:.seconds(8)) } catch { return }
            if task.isRunning { task.terminate() }
        }
        defer { watchdog.cancel() }
        let result=await withTaskCancellationHandler(operation:{ await reader.value },onCancel:{
            Task { @MainActor in if task.isRunning { task.terminate() } }
        })
        try Task.checkCancellation()
        guard active,result.1 == 0 else { throw ProtocolError.disconnected }
        guard let snapshot=SystemBatterySnapshot.parse(result.0,address:address) else { throw ProtocolError.disconnected }
        return snapshot
    }
    func close() { active=false;if process?.isRunning == true { process?.terminate() };process=nil }
}

public extension SystemBatterySnapshot {
    /// A one-off read for the open panel. Never opens a control channel.
    @MainActor static func read(address: String) async throws -> Self {
        let source = SystemBatteryTransport(address: address)
        defer { source.close() }
        try await source.open()
        return try await source.snapshot()
    }
}
