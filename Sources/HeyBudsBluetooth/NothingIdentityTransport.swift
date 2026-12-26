import Foundation
import HeyBudsProtocol

@MainActor public protocol NothingIdentityTransport: EarbudTransport {
    var verifiedModelCode: String? { get }
}

/// Close the passive Fast Pair connection before opening the control service.
/// A silent stream can fall back to a known profile's read-only identity query.
@MainActor public final class NothingVerifiedTransport: NothingIdentityTransport {
    public var onEvent: ((TransportEvent) -> Void)?
    public let label = "RFCOMM"
    public private(set) var verifiedModelCode: String?
    private(set) var pendingNativeIdentity: NothingProfile?
    private let identity: EarbudTransport
    private let control: EarbudTransport
    private let expectedProfile: NothingProfile?
    private let nativeFallback: NothingProfile?
    private let timeout: Double
    private var exchange: AsyncExchange<String>?
    private var generation = UUID()

    public init(identity: EarbudTransport, control: EarbudTransport, profile: NothingProfile? = nil, nativeFallback: NothingProfile? = nil, timeout: Double = 10) {
        self.identity = identity; self.control = control; self.expectedProfile = profile; self.timeout = timeout
        self.nativeFallback = nativeFallback?.hasNativeIdentityRead == true && profile == nil ? nativeFallback : nil
    }
    public func open() async throws {
        guard exchange == nil, verifiedModelCode == nil, pendingNativeIdentity == nil else { throw ProtocolError.unsupported }
        let token = generation, request = AsyncExchange<String>()
        exchange = request
        var codec = NothingModelIDCodec()
        var observedID: String?
        var conflictingIDs = false
        identity.onEvent = { event in
            switch event {
            case .data(let data):
                for id in codec.feed(data) {
                    if let observedID, observedID != id { conflictingIDs = true }
                    observedID = id
                    request.receive(.success(id))
                }
            case .closed: request.receive(.failure(ProtocolError.disconnected))
            }
        }
        do {
            do {
                let id = try await request.run(timeout: timeout, timeoutError: ProtocolError.timeout(0),
                                               abortSend: { [identity] in identity.close() },
                                               send: { [identity] in try await identity.open() })
                guard generation == token, !conflictingIDs,
                      let profile = NothingProfile.allCases.first(where:{ $0.fastPairIDs.contains(id) }),
                      expectedProfile == nil || expectedProfile == profile else { throw ProtocolError.unsupported }
                verifiedModelCode = profile.modelCode
            } catch where generation == token && observedID == nil && nativeFallback != nil
                        && ((error as? ProtocolError) == .timeout(0) || error is TransportFailure) {
                pendingNativeIdentity = nativeFallback
            }
            guard generation == token else { throw ProtocolError.disconnected }
            identity.onEvent = nil; identity.close(); exchange = nil
            try Task.checkCancellation()
            control.onEvent = { [weak self] event in
                guard let self, self.generation == token else { return }
                self.onEvent?(event)
            }
            try await control.open()
            guard generation == token else { throw ProtocolError.disconnected }
        } catch { if generation == token { close() }; throw error }
    }
    public func send(_ bytes: Data) async throws {
        if verifiedModelCode == nil {
            guard let profile = pendingNativeIdentity, bytes.count >= 10,
                  bytes == (try NothingFrameCodec.encode(profile.identityRead.frame(sequence:bytes[bytes.startIndex + 7]))) else { throw ProtocolError.unsupported }
        }
        try await control.send(bytes)
    }
    func acceptNativeIdentity(_ code: String) throws {
        guard let pendingNativeIdentity,
              pendingNativeIdentity.modelCode == code || (pendingNativeIdentity == .cmfBudsPro2 && code == "B195")
        else { throw ProtocolError.unsupported }
        verifiedModelCode = code; self.pendingNativeIdentity = nil
    }
    public func close() {
        generation = UUID(); verifiedModelCode = nil; pendingNativeIdentity = nil
        let pending = exchange; exchange = nil; pending?.cancel()
        identity.onEvent = nil; identity.close(); control.onEvent = nil; control.close()
    }
}
