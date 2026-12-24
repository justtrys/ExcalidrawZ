// Runs only inside the separately bundled QA app. Neither persistent store
// nor any file in this test comes from the user's library.
import Foundation
import CoreData

@MainActor
enum LinkedFolderSmoke {
    private struct Timer {
        let wall = ProcessInfo.processInfo.systemUptime
        let cpu = cpuTime()

        private static func cpuTime() -> Double {
            var time = timespec()
            clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &time)
            return Double(time.tv_sec) + Double(time.tv_nsec) / 1e9
        }

        func elapsed(_ label: String) -> String {
            String(format: "PERF %@ wall=%.2fms cpu=%.2fms", label,
                   (ProcessInfo.processInfo.systemUptime - wall) * 1000, (Self.cpuTime() - cpu) * 1000)
        }
    }

    private final class Saves: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private var main = false
        func record() {
            lock.withLock {
                count += 1
                main = main || Thread.isMainThread
            }
        }
        var total: Int { lock.withLock { count } }
        var onMain: Bool { lock.withLock { main } }
    }

    static func run(in dir: URL, note: (String) -> Void) async throws {
        func check(_ ok: Bool, _ message: String) throws {
            if !ok { throw CodexIssue.problem(message) }
            note("PASS " + message)
        }
        let fm = FileManager.default
        let scratch = dir.appendingPathComponent("FolderTest-" + UUID().uuidString, isDirectory: true)
        let rootURL = scratch.appendingPathComponent("Linked", isDirectory: true)
        let deep = rootURL.appendingPathComponent("b7/m3/l9", isDirectory: true)
        let file = deep.appendingPathComponent("Deep Diagram.excalidraw")
        try fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: scratch) }
        try await Task.detached(priority: .utility) {
            for branch in 0..<32 {
                for mid in 0..<16 {
                    for leaf in 0..<16 {
                        let url = rootURL.appendingPathComponent("b\(branch)/m\(mid)/l\(leaf)", isDirectory: true)
                        try fm.createDirectory(at: url, withIntermediateDirectories: true)
                    }
                }
            }
            try Data("{}".utf8).write(to: file)
            try Data("{}".utf8).write(to: rootURL.appendingPathComponent("Top.excalidraw"))
        }.value
        let container = NSPersistentContainer(name: "FolderTest",
            managedObjectModel: PersistenceController.shared.container.managedObjectModel)
        let store = try container.persistentStoreCoordinator.addPersistentStore(
            ofType: NSSQLiteStoreType, configurationName: "Local",
            at: scratch.appendingPathComponent("test.sqlite"), options: nil)
        defer { try? container.persistentStoreCoordinator.remove(store) }
        let context = container.viewContext
        let seededRoot = try LocalFolder(url: rootURL, context: context)
        try context.save()
        let id = seededRoot.objectID
        func count() throws -> Int {
            let fresh = container.newBackgroundContext()
            return try fresh.performAndWait {
                try fresh.count(for: NSFetchRequest<LocalFolder>(entityName: "LocalFolder"))
            }
        }
        let saves = Saves()
        let observer = NotificationCenter.default.addObserver(
            forName: .NSManagedObjectContextDidSave, object: nil, queue: nil
        ) { event in
            if let ctx = event.object as? NSManagedObjectContext,
               ctx.persistentStoreCoordinator === container.persistentStoreCoordinator { saves.record() }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        note("Synthetic tree: 8,737 directories including the root, two drawings")
        let seed = container.newBackgroundContext()
        try await seed.perform {
            let parent = try seed.existingObject(with: id) as! LocalFolder
            func child(_ name: String, _ parent: LocalFolder) -> LocalFolder {
                let node = LocalFolder(context: seed)
                node.url = parent.url!.appendingPathComponent(name, isDirectory: true)
                node.filePath = node.url!.filePath
                node.parent = parent
                return node
            }
            for b in 0..<32 {
                let branch = child("b\(b)", parent)
                for m in 0..<16 {
                    let mid = child("m\(m)", branch)
                    for l in 0..<16 { _ = child("l\(l)", mid) }
                }
            }
            try seed.save()
            seed.reset()
        }
        context.reset()
        try check(try count() == 8737, "preexisting linked hierarchy")
        let reader = LinkedFolderReader(container: container)
        let index = LinkedDrawingIndex(container: container)
        let roots = try LinkedDrawingIndex.roots(in: context)
        var timer = Timer()
        try await reader.resolveRoot(id)
        note(timer.elapsed("resolve on focus (collapsed)"))
        timer = Timer()
        let listing = try await reader.listing(id)
        note(timer.elapsed("expand one level"))
        try check(listing?.map(\.url.lastPathComponent) == ["Top.excalidraw"], "only direct files returned")
        timer = Timer()
        for _ in 0..<20 {
            try await reader.resolveRoot(id)
            try await reader.listing(id)
        }
        note(timer.elapsed("20 repeated activations with root expanded"))
        try check(saves.total == 1 && (try count()) == 8737, "unchanged tree retained, zero refresh saves")

        timer = Timer()
        let first = await index.snapshot(for: roots)
        note(timer.elapsed("cold recents"))
        try check(first.entries.count == 2, "deep drawing found once")
        timer = Timer()
        for _ in 0..<20 {
            let snapshot = await index.snapshot(for: roots)
            let found = await snapshot.matches("Deep")
            try checkMatch(found, file)
        }
        note(timer.elapsed("20 warm searches"))
        let next = deep.appendingPathComponent("Added.excalidraw")
        try Data("{}".utf8).write(to: next)
        index.changed(next.filePath)
        let changed = await index.snapshot(for: roots)
        try check(changed.entries.count == 3, "incremental index insertion")
        try fm.removeItem(at: next)
        index.changed(next.filePath)
        let removed = await index.snapshot(for: roots)
        try check(removed.entries.count == 2, "incremental index deletion")

        let fresh = rootURL.appendingPathComponent("Fresh", isDirectory: true)
        let nested = fresh.appendingPathComponent("One/Two", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        try fm.createDirectory(at: rootURL.appendingPathComponent(".hidden"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: rootURL.appendingPathComponent("loop"), withDestinationURL: rootURL)
        try Data().write(to: rootURL.appendingPathComponent("Image.excalidraw.svg"))
        try Data().write(to: rootURL.appendingPathComponent("Preview.excalidraw.png"))
        try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<30 {
                group.addTask { try await reader.listing(id)?.count ?? 0 }
            }
            for try await result in group where result != 3 { throw CodexIssue.problem("listing lost files") }
        }
        try check(try count() == 8738 && saves.total == 2,
                  "30 overlapping reads yield one insert and no recursion, hidden or symlink traversal")
        let newDrawing = nested.appendingPathComponent("Nested.excalidraw")
        try Data("{}".utf8).write(to: newDrawing)
        let target = try await reader.navigationID(for: newDrawing)
        let targetFolder = try target.flatMap { try context.existingObject(with: $0) as? LocalFolder }
        try check(try count() == 8740 && targetFolder?.url?.path == nested.path,
                  "opening an unvisited file populates only its missing ancestors")
        let outside = scratch.appendingPathComponent("LinkedBackup", isDirectory: true)
        let outsideID = try await reader.navigationID(for: outside.appendingPathComponent("Other.excalidraw"))
        try check(outsideID == nil, "path prefix alone does not grant linked-folder access")
        let renamed = rootURL.appendingPathComponent("Renamed", isDirectory: true)
        try fm.moveItem(at: fresh, to: renamed)
        let before = saves.total
        try await reader.listing(id, afterChange: true)
        try check(try count() == 8738 && saves.total == before + 1,
                  "replace a removed subtree in a single transaction")
        try fm.removeItem(at: renamed)
        try await reader.listing(id, afterChange: true)
        try check(try count() == 8737 && saves.total == before + 2 && !saves.onMain,
                  "background-only saves and no orphaned subfolders")
        try check(fm.fileExists(atPath: file.path), "unrelated drawing untouched")
        let moved = scratch.appendingPathComponent("Moved", isDirectory: true)
        try fm.moveItem(at: rootURL, to: moved)
        try await reader.resolveRoot(id)
        context.reset()
        let rebound = try context.existingObject(with: id) as? LocalFolder
        let movedFile = moved.appendingPathComponent("b7/m3/l9/Deep Diagram.excalidraw")
        let deepID = try await reader.navigationID(for: movedFile)
        try check(try count() == 8737 && rebound?.url?.path == moved.path && deepID != nil,
                  "renamed root keeps its bookmark and cached tree")
    }

    /// Exercise the mounted SwiftUI tree and real FSEvents stream separately
    /// from the performance fixture. Only this test's private root is linked.
    static func checkSidebar(layout: LayoutState, note: (String) -> Void) async throws {
        guard Bundle.main.bundleIdentifier == "io.github.justtrys.ExcalidrawZCodex.qa" else {
            throw CodexIssue.problem("Unexpected application")
        }
        let fm = FileManager.default
        let url = fm.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("Sidebar-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: url.appendingPathComponent("Alpha/Deep"), withIntermediateDirectories: true)
        let context = PersistenceController.shared.container.viewContext
        let folder = try LocalFolder(url: url, context: context)
        try context.save()
        let id = folder.objectID
        let reader = LinkedFolderReader.shared
        func children(_ parent: LocalFolder) throws -> [LocalFolder] {
            let request = NSFetchRequest<LocalFolder>(entityName: "LocalFolder")
            request.predicate = NSPredicate(format: "parent == %@", parent)
            return try context.fetch(request)
        }
        func expect(_ names: [String], in parent: LocalFolder, _ reason: String) async throws {
            for _ in 0..<75 {
                if try children(parent).compactMap({ $0.url?.lastPathComponent }).sorted() == names {
                    note("PASS " + reason)
                    return
                }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            throw CodexIssue.problem(reason)
        }
        do {
            layout.isSidebarPresented = true
            try await Task.sleep(nanoseconds: 900_000_000)
            guard try children(folder).isEmpty, try await reader.itemCount(id) == 1 else {
                throw CodexIssue.problem("collapsed tree unexpectedly read")
            }
            note("PASS mounted collapsed sidebar and count do not materialize children")
            NotificationCenter.default.post(name: .shouldExpandGroup, object: id)
            try await expect(["Alpha"], in: folder, "expand loads one level in the live sidebar")
            let alpha = try children(folder)[0]
            try await expect([], in: alpha, "grandchild remains lazy")
            NotificationCenter.default.post(name: .shouldExpandGroup, object: alpha.objectID)
            try await expect(["Deep"], in: alpha, "nested expansion works")
            let beta = url.appendingPathComponent("Beta", isDirectory: true)
            let gamma = url.appendingPathComponent("Gamma", isDirectory: true)
            try fm.createDirectory(at: beta, withIntermediateDirectories: true)
            try await expect(["Alpha", "Beta"], in: folder, "external creation observed")
            let childName = "Inside.excalidraw"
            try Data("{}".utf8).write(to: beta.appendingPathComponent(childName))
            let index = LinkedDrawingIndex.shared
            let roots: LinkedDrawingIndex.Roots = [id: url.path]
            let original = await index.snapshot(for: roots)
            guard original.entries.first?.url.path == beta.appendingPathComponent(childName).path else {
                throw CodexIssue.problem("directory index priming")
            }
            try fm.moveItem(at: beta, to: gamma)
            try await expect(["Alpha", "Gamma"], in: folder, "external rename observed")
            let moved = await index.snapshot(for: roots)
            guard moved.entries.count == 1, moved.entries.first?.url.path == gamma.appendingPathComponent(childName).path else {
                throw CodexIssue.problem("stale index after directory rename")
            }
            note("PASS warm search follows external folder rename without duplicate entries")
            try fm.removeItem(at: gamma)
            try await expect(["Alpha"], in: folder, "external deletion observed")
            let deleted = await index.snapshot(for: roots)
            guard deleted.entries.isEmpty else { throw CodexIssue.problem("stale index after removal") }
            note("PASS warm search drops removed folder entries")
            let service = FileSyncCoordinator.shared
            let resolved = try await folder.withSecurityScopedURL { (url: URL) async throws -> URL in url }
            try await service.addFolder(at: resolved, options: .default)
            let one = await service.fileChangesStream
            let two = await service.fileChangesStream
            var first = Set<String>(), second = Set<String>()
            let task1 = Task { @MainActor in
                for await event in one {
                    if case .created(let file) = event { first.insert(file.lastPathComponent) }
                }
            }
            let task2 = Task { @MainActor in
                for await event in two {
                    if case .created(let file) = event { second.insert(file.lastPathComponent) }
                }
            }
            defer { task1.cancel(); task2.cancel() }
            try Data("{}".utf8).write(to: url.appendingPathComponent("First.excalidraw"))
            for _ in 0..<40 {
                if first.contains("First.excalidraw") && second.contains("First.excalidraw") { break }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            guard first.contains("First.excalidraw") && second.contains("First.excalidraw") else {
                throw CodexIssue.problem("two listeners must observe a shared file event")
            }
            task1.cancel()
            try Data("{}".utf8).write(to: url.appendingPathComponent("Second.excalidraw"))
            for _ in 0..<40 {
                if second.contains("Second.excalidraw") { break }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            guard second.contains("Second.excalidraw") else { throw CodexIssue.problem("lost remaining listener") }
            note("PASS shared folder events reach two subscribers and survive one closing")
            try await reader.removeNavigationTree(id)
            try await Task.sleep(nanoseconds: 250_000_000)
            guard fm.fileExists(atPath: url.appendingPathComponent("Alpha/Deep").path),
                  folder.isDeleted || folder.managedObjectContext == nil else {
                throw CodexIssue.problem("unlink did not preserve files or merge")
            }
            note("PASS unlink preserves files and refreshes the mounted view")
        } catch {
            try? await reader.removeNavigationTree(id)
            try? fm.removeItem(at: url)
            throw error
        }
        try fm.removeItem(at: url)
    }

    private static func checkMatch(_ found: [URL], _ expected: URL) throws {
        guard found.count == 1, found[0].path == expected.path else {
            throw CodexIssue.problem("warm search result mismatched")
        }
    }
}
