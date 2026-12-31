import Foundation
import PangrupaCore

/// Local supplies its document store without coupling the CLI kit to the server.
public protocol CLIBackend: Sendable {
    var paths: AppPaths { get }
    func lockSettings() throws -> AnyObject
    func open(id: String?, writing: Bool, settings: SettingsStore?, transport: LLMTransport?) throws -> CLITransaction
}

public struct CLITransaction: Sendable {
    public let workspace: Workspace
    public let id: String?
    public let script: String?
    public let commit: @Sendable (TurnResult) throws -> Void

    public init(workspace: Workspace, id: String?, script: String?, commit: @escaping @Sendable (TurnResult) throws -> Void) {
        self.workspace = workspace
        self.id = id
        self.script = script
        self.commit = commit
    }
}
