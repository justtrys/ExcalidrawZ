//
//  LocalFolder+Persisitence.swift
//  ExcalidrawZ
//
//  Created by Dove Zachary on 2/25/25.
//

import Foundation
import CoreData
import SwiftUI
import UniformTypeIdentifiers

extension Notification.Name {
    static let localFolderResolvedLocationDidChange = Notification.Name("localFolderResolvedLocationDidChange")
}

enum LocalFolderLocationChangeUserInfoKey {
    static let oldURL = "oldURL"
    static let newURL = "newURL"
}

extension LocalFolder {

    struct ResolvedLocationChange: Sendable {
        let oldURL: URL
        let newURL: URL
    }

#if os(macOS)
    var bookmarkResolutionOptions: URL.BookmarkResolutionOptions {
        [.withSecurityScope]
    }
    var bookmarkCreationOptions: URL.BookmarkCreationOptions {
        [.withSecurityScope]
    }
#elseif os(iOS)
    // iOS document-picker bookmarks implicitly start their ephemeral security
    // scope when resolved. The matching stop happens after each operation.
    var bookmarkResolutionOptions: URL.BookmarkResolutionOptions { [] }
    var bookmarkCreationOptions: URL.BookmarkCreationOptions { [] }
#endif
    
    var scopedURL: URL? {
        get throws {
            try resolvedBookmark()?.url
        }
    }

    private func resolvedBookmark() throws -> (url: URL, isStale: Bool)? {
        guard let bookmarkData else { return nil }
        var isStale = false
        let url = try URL(
            resolvingBookmarkData: bookmarkData,
            options: bookmarkResolutionOptions,
            bookmarkDataIsStale: &isStale
        )
        return (url.standardizedFileURL, isStale)
    }
    
    public convenience init(url: URL, context: NSManagedObjectContext) throws {
        self.init(context: context)
        self.url = url
        self.filePath = url.filePath
        self.importedAt = Date()
        self.bookmarkData = try url.bookmarkData(
            options: bookmarkCreationOptions,
            includingResourceValuesForKeys: [.nameKey],
            relativeTo: nil
        )
    }
    
    public override func willSave() {
        super.willSave()
        setPrimitiveValue(url?.filePath, forKey: #keyPath(LocalFolder.filePath))
    }

    /// Reconciles the persisted folder tree with the URL currently resolved by
    /// the top-level security-scoped bookmark. Bookmarks can continue resolving
    /// after a folder is renamed or moved, while the Core Data URL remains a
    /// snapshot of the location that was originally linked.
    @discardableResult
    func refreshResolvedLocation(context: NSManagedObjectContext) throws -> ResolvedLocationChange? {
        guard parent == nil, let resolved = try resolvedBookmark() else { return nil }

        try Self.beginResolvedBookmarkAccess(to: resolved.url)
        defer { resolved.url.stopAccessingSecurityScopedResource() }

        let oldURL = (url ?? filePath.map { URL(fileURLWithPath: $0) })?.standardizedFileURL
        let locationChanged = oldURL?.path != resolved.url.path
        guard locationChanged || resolved.isStale else { return nil }

        let change = try context.performAndWait { () throws -> ResolvedLocationChange? in
            let previousURL = (self.url ?? self.filePath.map { URL(fileURLWithPath: $0) })?
                .standardizedFileURL

            if let previousURL, previousURL.path != resolved.url.path {
                try self.rebasePersistedURLs(
                    from: previousURL,
                    to: resolved.url,
                    context: context
                )
            } else {
                self.url = resolved.url
                self.filePath = resolved.url.filePath
            }

            self.bookmarkData = try resolved.url.bookmarkData(
                options: self.bookmarkCreationOptions,
                includingResourceValuesForKeys: [.nameKey],
                relativeTo: nil
            )

            if context.hasChanges {
                try context.save()
            }

            guard let previousURL, previousURL.path != resolved.url.path else { return nil }
            return ResolvedLocationChange(oldURL: previousURL, newURL: resolved.url)
        }

        if let change {
            let folderID = objectID
            DispatchQueue.main.async {
                // Apply session changes on the UI queue, after the rebase commits.
                for (url, fileID) in ExcalidrawFile.localFileURLIDMapping {
                    guard let next = url.rebased(from: change.oldURL, to: change.newURL) else { continue }
                    ExcalidrawFile.localFileURLIDMapping[url] = nil
                    ExcalidrawFile.localFileURLIDMapping[next] = fileID
                }
                NotificationCenter.default.post(
                    name: .localFolderResolvedLocationDidChange,
                    object: folderID,
                    userInfo: [
                        LocalFolderLocationChangeUserInfoKey.oldURL: change.oldURL,
                        LocalFolderLocationChangeUserInfoKey.newURL: change.newURL,
                    ]
                )
            }
        }
        return change
    }

    private func rebasePersistedURLs(
        from oldRootURL: URL,
        to newRootURL: URL,
        context: NSManagedObjectContext
    ) throws {
        for folder in try Self.cachedSubtrees([self], in: context) {
            if let sourceURL = folder.url ?? folder.filePath.map({ URL(fileURLWithPath: $0) }),
               let destinationURL = sourceURL.rebased(from: oldRootURL, to: newRootURL) {
                folder.url = URL(fileURLWithPath: destinationURL.path, isDirectory: true)
                folder.filePath = folder.url?.filePath
            }
        }

        let checkpointRequest = NSFetchRequest<LocalFileCheckpoint>(entityName: "LocalFileCheckpoint")
        for checkpoint in try context.fetch(checkpointRequest) {
            if let sourceURL = checkpoint.url,
               let destinationURL = sourceURL.rebased(from: oldRootURL, to: newRootURL) {
                checkpoint.url = destinationURL
            }
        }
    }

    private struct InvalidScopedURLError: Error {}
    private struct StartAccessingSecurityScopedResourceError: LocalizedError {
        var errorDescription: String? { "Start accessing security scoped resource failed." }
    }

    private static func beginSecurityScopedAccess(to url: URL) throws {
        guard url.startAccessingSecurityScopedResource() else {
            throw StartAccessingSecurityScopedResourceError()
        }
    }

    private static func beginResolvedBookmarkAccess(to url: URL) throws {
#if os(macOS)
        try beginSecurityScopedAccess(to: url)
#elseif os(iOS)
        // Resolving the document-picker bookmark starts access implicitly.
        // Calling startAccessing again can return false even though the URL is
        // accessible, so the resolved scope is balanced only by stop below.
#endif
    }

    private static func isPendingUbiquitousDownload(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [
            .isUbiquitousItemKey,
            .ubiquitousItemDownloadingStatusKey,
        ])
        return values?.isUbiquitousItem == true
            && values?.ubiquitousItemDownloadingStatus == .notDownloaded
    }

    /// Returns nil while a File Provider-backed directory is still being
    /// materialized. Callers must preserve their current UI or Core Data tree
    /// instead of interpreting that state as an empty directory.
    static func materializedDirectoryContents(
        at url: URL,
        includingPropertiesForKeys keys: [URLResourceKey]?,
        options: FileManager.DirectoryEnumerationOptions = []
    ) throws -> [URL]? {
#if os(iOS)
        if isPendingUbiquitousDownload(url) {
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            return nil
        }
#endif

        var contents = try FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: keys,
            options: options
        )

#if os(iOS)
        // Some File Provider implementations transiently return an empty first
        // enumeration immediately after a bookmark is restored.
        if contents.isEmpty {
            contents = try FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: keys,
                options: options
            )
            if contents.isEmpty, isPendingUbiquitousDownload(url) {
                try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                return nil
            }
        }
#endif
        return contents
    }

    private var securityScopeRoot: LocalFolder {
        var folder = self
        while let parent = folder.parent {
            folder = parent
        }
        return folder
    }

    private func resolvedAccessURLs() throws -> (target: URL, scope: URL) {
        let root = securityScopeRoot
        guard let scopeURL = try root.scopedURL else {
            throw InvalidScopedURLError()
        }

        let targetURL: URL
        if objectID == root.objectID {
            targetURL = scopeURL
        } else if let url {
            targetURL = url
        } else if let filePath {
            targetURL = URL(fileURLWithPath: filePath)
        } else {
            throw InvalidScopedURLError()
        }
        return (targetURL, scopeURL)
    }

    @discardableResult
    public func withSecurityScopedURL<T>(actions: (_ scopedURL: URL) throws -> T) throws -> T {
        let urls = try resolvedAccessURLs()
        try Self.beginResolvedBookmarkAccess(to: urls.scope)
        defer { urls.scope.stopAccessingSecurityScopedResource() }

        return try actions(urls.target)
    }

    @discardableResult
    public func withSecurityScopedURL<T>(actions: @escaping (_ scopedURL: URL) async throws -> T) async throws -> T {
        let urls = try resolvedAccessURLs()
        try Self.beginResolvedBookmarkAccess(to: urls.scope)
        defer { urls.scope.stopAccessingSecurityScopedResource() }
        return try await actions(urls.target)
    }

    static func withSecurityScopedAccessToContainingFolder<T>(
        for fileURL: URL,
        action: () async throws -> T
    ) async throws -> T {
        guard let bookmarkData = try await securityScopedBookmarkData(forLocalFileAt: fileURL) else {
            return try await action()
        }

        do {
            return try await withSecurityScopedBookmark(bookmarkData, action: action)
        } catch is StartAccessingSecurityScopedResourceError {
            // A direct Files open can provide a valid file-scoped grant even
            // when the saved containing-folder bookmark is unavailable.
            return try await action()
        }
    }

    static func modificationDate(forLocalFileAt fileURL: URL) async throws -> Date? {
        try await withSecurityScopedAccessToContainingFolder(for: fileURL) {
            try fileURL.resourceValues(
                forKeys: [.contentModificationDateKey]
            ).contentModificationDate
        }
    }

    static func rootFolder(
        containing url: URL,
        in context: NSManagedObjectContext
    ) throws -> LocalFolder? {
        let request = NSFetchRequest<LocalFolder>(entityName: "LocalFolder")
        request.predicate = NSPredicate(format: "parent == nil")

        return try context.fetch(request)
            .compactMap { folder -> (folder: LocalFolder, rootURL: URL)? in
                guard let folderPath = folder.filePath else { return nil }
                let rootURL = URL(fileURLWithPath: folderPath, isDirectory: true)
                    .standardizedFileURL
                guard url.isContained(in: rootURL) else { return nil }
                return (folder, rootURL)
            }
            .max { $0.rootURL.path.count < $1.rootURL.path.count }?
            .folder
    }

    /// Resolve just the ancestry of an explicitly opened file. A search result
    /// can be in a branch the sidebar has never expanded.
    static func navigationFolder(
        for fileURL: URL,
        in context: NSManagedObjectContext
    ) throws -> LocalFolder? {
        let parent = fileURL.deletingLastPathComponent().standardizedFileURL
        guard let root = try rootFolder(containing: parent, in: context),
              let rootURL = root.url?.standardizedFileURL else { return nil }
        if rootURL.path == parent.path { return root }

        var paths: [URL] = []
        var cursor = parent
        while cursor.path != rootURL.path {
            guard cursor.path != "/" else { return nil }
            paths.append(cursor)
            cursor.deleteLastPathComponent()
        }
        let request = NSFetchRequest<LocalFolder>(entityName: "LocalFolder")
        request.predicate = NSPredicate(format: "filePath IN %@", paths.map(\.filePath))
        let existing = Dictionary(grouping: try context.fetch(request), by: \.filePath)
        return try root.withSecurityScopedURL { scoped in
            guard scoped.hasSameFileSystemPath(as: rootURL) else { return root }
            var current = root
            for url in paths.reversed() {
                if let saved = existing[url.filePath]?.first(where: { $0.parent == current }) {
                    current = saved
                } else {
                    guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isHiddenKey, .isSymbolicLinkKey]),
                          values.isDirectory == true, values.isSymbolicLink != true,
                          values.isHidden != true else { break }
                    current = current.addNavigationChild(at: url, in: context)
                }
            }
            if context.hasChanges { try context.save() }
            return current
        }
    }

    private static func securityScopedBookmarkData(forLocalFileAt fileURL: URL) async throws -> Data? {
        let context = PersistenceController.shared.newTaskContext()

        return try await context.perform {
            // The picker grant belongs to a top-level linked folder and already
            // covers its descendants. Child bookmarks are navigation metadata;
            // using the root avoids provider-specific descendant bookmark behavior.
            return try rootFolder(containing: fileURL, in: context)?.bookmarkData
        }
    }

    private static func withSecurityScopedBookmark<T>(
        _ bookmarkData: Data,
        action: () async throws -> T
    ) async throws -> T {
        var isStale = false
#if os(macOS)
        let options: URL.BookmarkResolutionOptions = [.withSecurityScope]
#else
        let options: URL.BookmarkResolutionOptions = []
#endif
        let scopedURL = try URL(
            resolvingBookmarkData: bookmarkData,
            options: options,
            bookmarkDataIsStale: &isStale
        )

        try beginResolvedBookmarkAccess(to: scopedURL)
        defer { scopedURL.stopAccessingSecurityScopedResource() }

        return try await action()
    }

    /// Descendants use the top-level bookmark (see resolvedAccessURLs).
    /// Preserve existing bookmarks but do not mint thousands of redundant
    /// security-scoped bookmarks when a wide directory is first expanded.
    @discardableResult
    private func addNavigationChild(at url: URL, in context: NSManagedObjectContext) -> LocalFolder {
        let child = LocalFolder(context: context)
        child.url = url
        child.filePath = url.filePath
        child.importedAt = Date()
        child.parent = self
        return child
    }

    struct Drawing: Equatable, Sendable {
        let url: URL
        let modified: Date?
        let created: Date?
    }

    /// One directory listing feeds both halves of the sidebar. Never descend
    /// into the listed directories, even when their children are cached.
    func readLevel(in context: NSManagedObjectContext) throws -> [Drawing]? {
        try withSecurityScopedURL { directory in
            // Leave the current tree untouched until the root rename commits.
            guard url?.hasSameFileSystemPath(as: directory) == true else { return nil }
            guard let contents = try Self.materializedDirectoryContents(
                at: directory,
                includingPropertiesForKeys: [
                    .isDirectoryKey, .isHiddenKey, .isSymbolicLinkKey,
                    .contentModificationDateKey, .creationDateKey
                ]
            ) else { return nil }

            var drawings: [Drawing] = []
            var directories: [String: URL] = [:]
            var unknown: Set<String> = []
            for item in contents {
                guard let info = try? item.resourceValues(forKeys: [
                    .isDirectoryKey, .isHiddenKey, .isSymbolicLinkKey,
                    .contentModificationDateKey, .creationDateKey
                ]), let isDirectory = info.isDirectory else {
                    // A provider can temporarily fail to return metadata.
                    unknown.insert(item.standardizedFileURL.filePath)
                    continue
                }
                if isDirectory {
                    if info.isHidden != true, info.isSymbolicLink != true {
                        let canonical = item.standardizedFileURL
                        directories[canonical.filePath] = canonical
                    }
                } else if item.pathExtension == "excalidraw" ||
                            (["svg", "png"].contains(item.pathExtension)
                             && item.deletingPathExtension().pathExtension == "excalidraw") {
                    drawings.append(Drawing(url: item.standardizedFileURL, modified: info.contentModificationDate, created: info.creationDate))
                }
            }

            let request = NSFetchRequest<LocalFolder>(entityName: "LocalFolder")
            request.predicate = NSPredicate(format: "parent == %@", self)
            request.returnsObjectsAsFaults = false
            var missing: [LocalFolder] = []
            for child in try context.fetch(request) {
                guard let path = child.url?.standardizedFileURL.filePath ?? child.filePath,
                      !unknown.contains(path) else { continue }
                if directories.removeValue(forKey: path) == nil {
                    missing.append(child)
                }
            }
            if !directories.isEmpty {
                // A separately linked root belongs to the user, not this cache.
                let roots = NSFetchRequest<LocalFolder>(entityName: "LocalFolder")
                roots.predicate = NSPredicate(format: "parent == nil")
                for root in try context.fetch(roots) {
                    if let path = root.url?.standardizedFileURL.filePath ?? root.filePath { directories[path] = nil }
                }
                for directory in directories.values {
                    addNavigationChild(at: directory, in: context)
                }
            }
            try Self.deleteSubtrees(missing, in: context)
            if context.hasChanges { try context.save() }
            return drawings
        }
    }

    /// The model uses Nullify, so explicitly delete cached descendants. Fetch
    /// by level and commit once, without a fetch/save pair for every node.
    static func deleteSubtrees(_ roots: [LocalFolder], in context: NSManagedObjectContext) throws {
        guard !roots.isEmpty else { return }
        for node in try cachedSubtrees(roots, in: context).reversed() { context.delete(node) }
    }

    private static func cachedSubtrees(_ roots: [LocalFolder], in context: NSManagedObjectContext) throws -> [LocalFolder] {
        var level = roots
        var all = roots
        // Bound SQLite bind parameters even for very wide directories.
        while !level.isEmpty {
            var next: [LocalFolder] = []
            for start in stride(from: 0, to: level.count, by: 400) {
                let parents = Array(level[start...].prefix(400))
                let request = NSFetchRequest<LocalFolder>(entityName: "LocalFolder")
                request.predicate = NSPredicate(format: "parent IN %@", parents)
                request.returnsObjectsAsFaults = false
                next.append(contentsOf: try context.fetch(request))
            }
            all.append(contentsOf: next)
            level = next
        }
        return all
    }

    func getFiles<T>(
        deep: Bool,
        properties: [URLResourceKey]? = nil,
        action: (_ fileURL: URL) throws -> T = { $0 }
    ) throws -> [T] {
        try self.withSecurityScopedURL { scopedURL in
            let filemanager = FileManager.default
            if deep {
                guard let enumerator = filemanager.enumerator(at: scopedURL, includingPropertiesForKeys: properties) else {
                    return []
                }
                var results: [T] = []
                for case let file as URL in enumerator {
                    if file.pathExtension == "excalidraw" {
                        try results.append(action(file))
                    }
                }
                return results
            } else {
                let urls = try filemanager.contentsOfDirectory(at: scopedURL, includingPropertiesForKeys: properties)
                return try urls.filter({
                    $0.pathExtension == "excalidraw"
                }).map {
                    try action($0)
                }
            }
        }
    }
    
    func getFolders() throws -> [URL] {
        try self.withSecurityScopedURL { scopedURL in
            let filemanager = FileManager.default
            let urls = try filemanager.contentsOfDirectory(
                at: scopedURL,
                includingPropertiesForKeys: []
            )
            return urls.filter({ $0.isDirectory })
        }
    }

    /// Check if folder path exists and is accessible
    /// - Returns: Result with success or error with localized description
    func checkPathExists() -> Result<Void, LocalFolderPathError> {
        do {
            return try withSecurityScopedURL { url in
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(
                    atPath: url.filePath,
                    isDirectory: &isDirectory
                ), isDirectory.boolValue {
                    return .success(())
                }
                return .failure(
                    LocalFolderPathError(
                        message: "The folder \"\(url.lastPathComponent)\" could not be found. It may have been moved or deleted.\n\nPath: \(url.filePath)"
                    )
                )
            }
        } catch {
            return .failure(
                LocalFolderPathError(
                    message: error.localizedDescription
                )
            )
        }
    }
}

/// Error type for LocalFolder path validation
struct LocalFolderPathError: LocalizedError {
    let message: String

    var errorDescription: String? {
        message
    }

//    func moveUnder(destination url: URL) throws {
//        guard let sourceURL = self.url,
//              let enumerator = FileManager.default.enumerator(
//                at: sourceURL,
//                includingPropertiesForKeys: [.isDirectoryKey]
//              ) else {
//            return
//        }
//        
//        try withSecurityScopedURL { scopedURL in
//            let fileCoordinator = NSFileCoordinator()
//            let filemanager = FileManager.default
//            
//            var destinationURL = url.appendingPathComponent(
//                self.name ?? scopedURL.lastPathComponent,
//                conformingTo: .directory
//            )
//            
//            var i = 1
//            while filemanager.fileExists(atPath: destinationURL.filePath) {
//                destinationURL = url.appendingPathComponent(
//                    self.name ?? scopedURL.lastPathComponent + " (\(i))",
//                    conformingTo: .directory
//                )
//            }
//            // Move
//            fileCoordinator.coordinate(
//                writingItemAt: scopedURL,
//                options: .forMoving,
//                writingItemAt: destinationURL,
//                options: .forReplacing,
//                error: nil
//            ) { src, dist in
//                try? FileManager.default.moveItem(
//                    at: src,
//                    to: dist
//                )
//            }
//        }
//    }
}
