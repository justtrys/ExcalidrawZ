import CoreData
import Foundation

/// One serial Core Data queue for linked-folder navigation, shared by windows.
/// Only immutable values and permanent IDs cross the queue boundary. A private
/// context with the default error merge policy cannot silently overwrite a
/// concurrent move/unlink in the UI; each request starts with a fresh snapshot.
actor LinkedFolderReader {
    static let shared = LinkedFolderReader()
    private let context: NSManagedObjectContext

    init(container: NSPersistentContainer = PersistenceController.shared.container) {
        context = container.newBackgroundContext()
    }

    private typealias Listing = [LocalFolder.Drawing]?
    private var pending: [NSManagedObjectID: Task<Listing, Error>] = [:]
    private var resolving: [NSManagedObjectID: Task<Void, Error>] = [:]

    func resolveRoot(_ id: NSManagedObjectID) async throws {
        if let existing = resolving[id] { return try await existing.value }
        let work = Task { [context] in
            try await context.perform {
                defer { context.reset() }
                guard let root = try? context.existingObject(with: id) as? LocalFolder else { return }
                try root.refreshResolvedLocation(context: context)
            }
        }
        resolving[id] = work
        defer { resolving[id] = nil }
        try await work.value
    }

    /// If an edit arrives during a read, it needs a fresh snapshot after that
    /// read. Concurrent ordinary requests (e.g. rows + files) share one pass.
    @discardableResult
    func listing(_ id: NSManagedObjectID, afterChange: Bool = false) async throws -> [LocalFolder.Drawing]? {
        try Task.checkCancellation()
        if afterChange, let previous = pending[id] {
            _ = await previous.result
            try Task.checkCancellation()
            if pending[id] == previous { pending[id] = nil }
        }
        if let existing = pending[id] { return try await existing.value }
        let work = Task<Listing, Error> { [context] in
            try await context.perform {
                defer { context.reset() }
                guard let folder = try? context.existingObject(with: id) as? LocalFolder else { return nil }
                return try folder.readLevel(in: context)
            }
        }
        pending[id] = work
        defer { if pending[id] == work { pending[id] = nil } }
        return try await work.value
    }

    /// Home cards show child counts without materializing navigation nodes.
    func itemCount(_ id: NSManagedObjectID) async throws -> Int? {
        try Task.checkCancellation()
        let context = context
        return try await context.perform {
            defer { context.reset() }
            guard let folder = try? context.existingObject(with: id) as? LocalFolder else { return nil }
            return try folder.withSecurityScopedURL { url in
                guard let items = try LocalFolder.materializedDirectoryContents(
                    at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
                ) else { return nil }
                return items.reduce(into: 0) { count, item in
                    if item.pathExtension == "excalidraw" || item.isDirectory { count += 1 }
                }
            }
        }
    }

    /// Unlinking only removes navigation records. File operations, if any,
    /// must already have succeeded before this is requested.
    func removeNavigationTree(_ id: NSManagedObjectID) async throws {
        let context = context
        try await context.perform {
            defer { context.reset() }
            guard let folder = try? context.existingObject(with: id) as? LocalFolder else { return }
            try LocalFolder.deleteSubtrees([folder], in: context)
            if context.hasChanges { try context.save() }
        }
    }

    func navigationID(for file: URL) async throws -> NSManagedObjectID? {
        let context = context
        return try await context.perform {
            defer { context.reset() }
            return try LocalFolder.navigationFolder(for: file, in: context)?.objectID
        }
    }
}
