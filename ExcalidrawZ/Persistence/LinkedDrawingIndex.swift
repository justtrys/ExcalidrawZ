import Combine
import CoreData
import Foundation

/// Recents and search need a recursive view, unlike the sidebar. Build it only
/// on demand, once per linked root, without populating the navigation tree.
/// The cache contains names/URLs and dates, never drawing contents.
@MainActor
final class LinkedDrawingIndex: ObservableObject {
    static let shared = LinkedDrawingIndex()
    typealias Roots = [NSManagedObjectID: String]

    struct Entry: Equatable, Sendable {
        let url: URL
        let date: Date
    }

    struct Snapshot: Sendable {
        let entries: [Entry]

        func matches(_ query: String) async -> [URL] {
            entries.compactMap { entry in
                query.isEmpty || entry.url.deletingPathExtension().lastPathComponent.contains(query)
                    ? entry.url : nil
            }
        }
    }

    private let context: NSManagedObjectContext
    private var roots: Roots = [:]
    private var cache: Snapshot?
    private var builtAt: TimeInterval = 0
    private var pending: Task<Void, Never>?
    private var dirty: Set<String> = []
    private var subtrees: Set<String> = []
    private var rebuild = false
    private var notification: Task<Void, Never>?
    @Published private(set) var revision = 0

    init(container: NSPersistentContainer = PersistenceController.shared.container) {
        context = container.newBackgroundContext()
    }

    static func roots(in context: NSManagedObjectContext) throws -> Roots {
        let request = NSFetchRequest<LocalFolder>(entityName: "LocalFolder")
        request.predicate = NSPredicate(format: "parent == nil")
        return Dictionary(uniqueKeysWithValues: try context.fetch(request).map { ($0.objectID, $0.filePath ?? "") })
    }

    /// Fold a burst of file events into one update. No filesystem work is
    /// scheduled until Home or Search asks for the next snapshot.
    func changed(_ path: String? = nil) {
        guard cache != nil || pending != nil else { return }
        if let path, !rebuild, dirty.count < 2048 {
            dirty.insert(path)
        } else {
            rebuild = true
            dirty.removeAll()
        }
        notify()
    }

    /// macOS may report the rename of a directory without its descendants.
    /// Refresh the moved branches only. An ordinary mkdir needs no traversal.
    func movedDirectories(_ paths: Set<String>) {
        guard !paths.isEmpty, !rebuild, cache != nil || pending != nil else { return }
        subtrees.formUnion(paths)
        if subtrees.count > 512 {
            subtrees.removeAll()
            rebuild = true
        }
        notify()
    }

    private func notify() {
        guard notification == nil else { return }
        notification = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            self?.notification = nil
            self?.revision &+= 1
        }
    }

    func snapshot(for requested: Roots) async -> Snapshot {
        while let pending { await pending.value }
        // A bounded validity window recovers from events missed while asleep,
        // or external moves. Expiry alone never schedules any work.
        let now = ProcessInfo.processInfo.systemUptime
        let full = cache == nil || requested != roots || rebuild || now - builtAt >= 120
        if !full, dirty.isEmpty, subtrees.isEmpty, let cache { return cache }
        let changes = dirty
        let moved = subtrees
        subtrees.removeAll()
        dirty.removeAll()
        rebuild = false
        let previous = full ? nil : cache
        let work = Task { [context] in
            let result = await context.perform {
                defer { context.reset() }
                var files: [String: Entry] = [:]
                func hasMovedAncestor(_ path: String) -> Bool {
                    guard !moved.isEmpty else { return false }
                    var parent = (path as NSString).deletingLastPathComponent
                    while !parent.isEmpty && parent != "/" {
                        if moved.contains(parent) { return true }
                        parent = (parent as NSString).deletingLastPathComponent
                    }
                    return false
                }
                if let previous {
                    for entry in previous.entries where !changes.contains(entry.url.filePath)
                            && !hasMovedAncestor(entry.url.filePath) {
                        files[entry.url.filePath] = entry
                    }
                }
                let branches = moved.filter { !hasMovedAncestor($0) }
                for id in requested.keys {
                    guard let root = try? context.existingObject(with: id) as? LocalFolder else { continue }
                    try? root.withSecurityScopedURL { scoped in
                        func collect(_ url: URL) {
                            guard url.pathExtension == "excalidraw",
                                  let info = try? url.resourceValues(forKeys: [
                                    .isDirectoryKey, .contentModificationDateKey, .creationDateKey
                                  ]), info.isDirectory != true else { return }
                            // Recursive enumeration may return physical URLs
                            // even for a logical /var or /tmp bookmark.
                            let canonical = url.standardizedFileURL
                            files[canonical.filePath] = Entry(url: canonical, date: max(
                                info.contentModificationDate ?? .distantPast, info.creationDate ?? .distantPast
                            ))
                        }
                        func scan(_ directory: URL) {
                            guard let urls = FileManager.default.enumerator(
                                at: directory, includingPropertiesForKeys: [], options: [.skipsHiddenFiles]
                            ) else { return }
                            for case let url as URL in urls where url.pathExtension == "excalidraw" {
                                collect(url)
                            }
                        }
                        if previous == nil {
                            scan(scoped)
                            return
                        }
                        for path in changes {
                            let file = URL(fileURLWithPath: path, isDirectory: false)
                            if file.isContained(in: scoped) { collect(file) }
                        }
                        for path in branches {
                            let branch = URL(fileURLWithPath: path, isDirectory: true)
                            guard branch.isContained(in: scoped),
                                  let info = try? branch.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                                  info.isDirectory == true, info.isSymbolicLink != true else { continue }
                            scan(branch)
                        }
                    }
                }
                return Snapshot(entries: files.values.sorted {
                    $0.date == $1.date ? $0.url.path < $1.url.path : $0.date > $1.date
                })
            }
            self.cache = result
            self.roots = requested
            if full { self.builtAt = now }
            self.pending = nil
        }
        pending = work
        await work.value
        return cache ?? Snapshot(entries: [])
    }
}
