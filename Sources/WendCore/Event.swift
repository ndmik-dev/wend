import Foundation

/// What the Apple Event handler reads at arrival (SPEC §3): the received text, the sender and the modifier flags.
public struct ReceivedEvent: Sendable, Equatable {
    public var text: String
    public var senderPID: Int32?
    /// `CGEventFlags` raw value read with `CGEventSource.flagsState(.combinedSessionState)`.
    public var flags: UInt64

    public init(text: String, senderPID: Int32?, flags: UInt64) {
        self.text = text
        self.senderPID = senderPID
        self.flags = flags
    }
}

/// The `CGEventFlags` masks Wend reads; every other bit (caps lock, fn, device bits) is ignored.
public enum EventFlags {
    public static let shift: UInt64 = 0x2_0000
    public static let control: UInt64 = 0x4_0000
    public static let option: UInt64 = 0x8_0000
    public static let command: UInt64 = 0x10_0000
}

extension LinkContext {
    public init(flags: UInt64, source: Source?) {
        var modifiers: Set<Modifier> = []
        if flags & EventFlags.shift != 0 { modifiers.insert(.shift) }
        if flags & EventFlags.command != 0 { modifiers.insert(.command) }
        if flags & EventFlags.control != 0 { modifiers.insert(.control) }
        self.init(source: source, modifiers: modifiers, option: flags & EventFlags.option != 0)
    }
}

/// `keySenderPIDAttr`, else the pid word of `keySenderAuditTokenAttr` (an `audit_token_t`, pid at index 5).
public func senderPID(attribute: Int32?, auditToken: Data?) -> Int32? {
    if let attribute, attribute > 0 { return attribute }
    guard let auditToken, auditToken.count >= 24 else { return nil }
    let pid = auditToken.withUnsafeBytes { Int32(bitPattern: $0.loadUnaligned(fromByteOffset: 20, as: UInt32.self)) }
    return pid > 0 ? pid : nil
}

/// SPEC §2 from the event on: source, modifiers, then the same decision `wend test` makes.
public func decide(_ event: ReceivedEvent, _ processes: any ProcessTable, lastActiveApp: String?,
                   _ config: Config, _ environment: RoutingEnvironment) -> Route {
    let source = resolveSource(senderPID: event.senderPID, processes, lastActiveApp: lastActiveApp)
    return decide(event.text, LinkContext(flags: event.flags, source: source), config, environment)
}
