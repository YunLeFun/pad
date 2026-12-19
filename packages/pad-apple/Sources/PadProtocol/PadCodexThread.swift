import Foundation

/// Only display metadata crosses the paired control connection.
public struct PadCodexThread: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let projectID: UUID
    public let project: String
    public let title: String
    public let updatedAt: Date

    public init(id: UUID, projectID: UUID, project: String, title: String, updatedAt: Date) {
        self.id = id
        self.projectID = projectID
        self.project = project
        self.title = title
        self.updatedAt = updatedAt
    }
}
