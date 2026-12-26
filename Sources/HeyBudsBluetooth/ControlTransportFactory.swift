import HeyBudsProtocol

@MainActor public enum ControlTransportFactory {
    public static func make(device:DeviceCandidate,family:EarbudFamily,kind:String,px8RouteIsCurrent:(() -> Bool)?=nil) throws -> any EarbudTransport {
        guard !device.systemAudioOnly, family.transportKinds(for:device.protocolName).contains(kind) else { throw ProtocolError.unsupported }
        if kind == "BLE", device.ambiguousBLE { throw TransportFailure.ambiguousPeer }
        if family == .xiaomi,let profile=XiaomiProfile.named(device.protocolName) {
            if kind == "System",profile.hasSystemBattery,let address=device.classicAddress {
                return SystemBatteryTransport(address:address)
            }
            if kind == "BLE" { return BLETransport(name:device.name,profile:.xiaomi) }
            if kind == "RFCOMM",let address=device.classicAddress { return try RFCOMMTransport(address:address,xiaomi:profile) }
            throw ProtocolError.unsupported
        }
        if kind == "BLE" {
            if family == .vivo, EarbudFamily.normalize(device.name) == "vivotws5" {
                guard device.stillMatchesCompanion(device) else { throw ProtocolError.unsupported }
                return BLETransport(name:device.name,profile:.vivoTWS5)
            }
            if family == .bowersWilkins {
                guard device.audioConnected,device.permitsVendorBLE,device.advertisedControlFamilies.isEmpty,
                      Px8S2Protocol.matches(device.name),let px8RouteIsCurrent,px8RouteIsCurrent() else { throw ProtocolError.unsupported }
                return Px8S2Transport(validRoute:px8RouteIsCurrent)
            }
            if family == .baseus || family == .qcy {
                guard device.audioConnected, device.permitsVendorBLE, device.advertisedControlFamilies.isEmpty else {
                    throw ProtocolError.unsupported
                }
                if family == .baseus, let p = BaseusProfile.named(device.protocolName), BaseusProfile.named(device.name) == p {
                    return BLETransport(name: device.name, profile: .baseus)
                }
                if family == .qcy, let p = QCYProfile.named(device.protocolName), QCYProfile.named(device.name) == p {
                    return BLETransport(name: device.name, profile: .qcy)
                }
                throw ProtocolError.unsupported
            }
            if family == .oppo { return BLETransport(name:device.name) }
            if family == .bose,BoseProfile.named(device.protocolName)?.prefersBLE == true { return BLETransport(name:device.name,profile:.bose) }
            if family == .jbl,JBLProfile.named(device.protocolName)?.usesBLE == true { return BLETransport(name:device.name,profile:.jbl) }
            throw ProtocolError.unsupported
        }
        guard kind == "RFCOMM",let address=device.classicAddress else { throw ProtocolError.unsupported }
        if family == .soundcore,let profile=SoundcoreProfile.named(device.protocolName) { return try RFCOMMTransport(address:address,soundcore:profile) }
        if family == .jbl,let profile=JBLProfile.named(device.protocolName) { return try RFCOMMTransport(address:address,jbl:profile) }
        if family == .bose,let profile=BoseProfile.named(device.protocolName),profile.requiresProductCheck { return try RFCOMMTransport(address:address,bose:profile) }
        if family == .nothing, device.hasFastPairService || NothingProfile.named(device.protocolName)?.hasNativeIdentityRead == false {
            return try NothingVerifiedTransport(identity:RFCOMMTransport(address:address,serviceUUID:NothingProfile.identityService),
                                                control:RFCOMMTransport(address:address,serviceUUID:NothingProfile.service),
                                                nativeFallback:NothingProfile.named(device.protocolName))
        }
        guard let service=device.controlServiceUUID ?? family.serviceUUID(for:device.protocolName) else { throw ProtocolError.unsupported }
        return try RFCOMMTransport(address:address,serviceUUID:service)
    }
}
