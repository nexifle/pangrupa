import Foundation
import PangrupaCore

/// Register server-owned children so Quit can also interrupt model discovery.
enum AgyModels {
    static func list(_ agent: ACPAgent, directory: URL, timeout: Duration = .seconds(10)) async throws -> ModelList {
        do {
            return try await AgyDiscovery.list(agent, directory: directory, timeout: timeout,
                                               launch: WorkerPool.shared.launch, remove: WorkerPool.shared.remove)
        } catch let error as DiscoveryError {
            throw Failure("connection", error.localizedDescription)
        }
    }
}
