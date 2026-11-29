public struct DebugLogCmdArgs: CmdArgs {
    public let rawArgs: EquatableNoop<[String]>
    public init(rawArgs: [String]) { self.rawArgs = .init(rawArgs) }
    public static let parser: CmdParser<Self> = cmdParser(
        kind: .debugLog,
        allowInConfig: true,
        help: debug_log_help_generated,
        options: [:],
        arguments: [newArgParser(\.targetState, { arg, _ in parseEnum(arg, ToggleEnum.self) }, mandatoryArgPlaceholder: ToggleEnum.unionLiteral)],
    )
    /*conforms*/ public var windowId: UInt32?
    /*conforms*/ public var workspaceName: WorkspaceName?
    public var targetState: Lateinit<ToggleEnum> = .uninitialized
}
