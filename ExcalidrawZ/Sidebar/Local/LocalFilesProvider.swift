//
//  LocalFilesProvider.swift
//  ExcalidrawZ
//
//  Created by Chocoford on 12/22/25.
//

import SwiftUI
import SwiftyAlert
import CoreData
import Logging
import Combine

import ChocofordUI

private let localFilesProviderLogger = Logger(label: "LocalFilesProvider")

struct LocalFilesProvider<Content: View>: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.alertToast) private var alertToast
    
    @EnvironmentObject private var fileState: FileState
    @EnvironmentObject private var localFolderState: LocalFolderState
    
    @ObservedObject var folder: LocalFolder
    var sortField: ExcalidrawFileSortField
    var content: (_ files: [URL], _ updateFlag: [URL : Date]) -> Content
    
    init(
        folder: LocalFolder,
        sortField: ExcalidrawFileSortField,
        @ViewBuilder content: @escaping (_ files: [URL], _ updateFlag: [URL : Date]) -> Content
    ) {
        self.folder = folder
        self.sortField = sortField
        self.content = content
    }
    
    static func withSibling(
        file: URL,
        sortField: ExcalidrawFileSortField,
        @ViewBuilder content: @escaping (_ files: [URL], _ updateFlag: [URL : Date]) -> Content
    ) -> Self? {
        let fetchRequest = NSFetchRequest<LocalFolder>(entityName: "LocalFolder")
        fetchRequest.predicate = NSPredicate(format: "filePath == %@", file.deletingLastPathComponent().filePath)
        fetchRequest.fetchLimit = 1
        
        guard let folder = (try? PersistenceController.shared.container.viewContext.fetch(fetchRequest))?.first else {
            return nil
        }
        
        return LocalFilesProvider(
            folder: folder,
            sortField: sortField,
            content: content
        )
    }
    
    
    @State private var revision = 0
    @State private var appliedRevision = 0
    @State private var presentation = Presentation()

    private struct LoadKey: Equatable {
        let id: NSManagedObjectID
        let path: String
        let active: Bool
        let field: ExcalidrawFileSortField
        let revision: Int
    }

    private struct Presentation: Equatable {
        var path = ""
        var files: [URL] = []
        var flags: [URL: Date] = [:]
        var field: ExcalidrawFileSortField = .name
        var entries: [LocalFolder.Drawing] = []
    }

    var body: some View {
        let path = folder.url?.standardizedFileURL.path ?? ""
        let key = LoadKey(id: folder.objectID, path: path, active: scenePhase == .active,
                          field: sortField, revision: revision)
        let current = presentation.path == path ? presentation : Presentation()
        content(current.files, current.flags)
            .task(id: key) {
                guard !path.isEmpty, !key.id.isTemporaryID, !folder.isDeleted else { return }
                do {
                    let entries: [LocalFolder.Drawing]
                    let invalidated = appliedRevision != key.revision
                    if !invalidated, presentation.path == path, presentation.field != key.field {
                        entries = presentation.entries
                    } else {
                        if !key.active, !invalidated, presentation.path == path { return }
                        if invalidated { try await Task.sleep(nanoseconds: 120_000_000) }
                        guard let snapshot = try await LinkedFolderReader.shared.listing(
                            key.id, afterChange: invalidated
                        ) else { return }
                        entries = snapshot
                    }
                    try Task.checkCancellation()
                    let activeURL: URL?
                    if case .localFile(let url) = fileState.currentActiveFile { activeURL = url }
                    else { activeURL = nil }
                    let next = await Self.prepare(entries, key: key, active: activeURL)
                    try Task.checkCancellation()
                    // Identical listings must not invalidate every thumbnail.
                    if invalidated { appliedRevision = key.revision }
                    if presentation != next { presentation = next }
                } catch is CancellationError {
                    return
                } catch {
                    if !Task.isCancelled { alertToast(error) }
                }
            }
            .onReceive(localFolderState.itemCreatedPublisher
                .merge(with: localFolderState.itemUpdatedPublisher, localFolderState.itemRenamedPublisher)
            ) { changed in
                if isDirectChild(changed) { revision &+= 1 }
            }
            .onReceive(localFolderState.itemRemovedPublisher) { removed in
                guard isDirectChild(removed) else { return }
                handleItemRemoved(path: removed)
                revision &+= 1
            }
            .onReceive(localFolderState.itemsMovedPublisher) { mapping in
                if mapping.contains(where: { isDirectChild($0.key.filePath) || isDirectChild($0.value.filePath) }) {
                    revision &+= 1
                }
            }
            .onReceive(localFolderState.refreshFilesPublisher) { _ in revision &+= 1 }
            .onReceive(NotificationCenter.default.publisher(for: .localFolderAvailabilityDidChange)) { notification in
                if notification.object as? NSManagedObjectID == key.id { revision &+= 1 }
            }
            .onReceive(NotificationCenter.default.publisher(for: .linkedDirectoryDidChange)) { notification in
                if (notification.object as? Set<String>)?.contains(path) == true { revision &+= 1 }
            }
    }

    /// Keep filesystem work and large sorts off SwiftUI's update pass.
    private nonisolated static func prepare(
        _ entries: [LocalFolder.Drawing], key: LoadKey, active: URL?
    ) async -> Presentation {
        let sorted = ExcalidrawFileSortProvider.sorted(entries, by: key.field) { item in
            .init(name: item.url.deletingPathExtension().lastPathComponent,
                  updatedAt: item.modified, createdAt: item.created)
        }
        let activePath = active?.standardizedFileURL.path
        var result = Presentation(path: key.path, field: key.field, entries: entries)
        for item in sorted {
            let url: URL
            if let active, item.url.standardizedFileURL.path == activePath {
                // Keep File Provider identity stable across enumeration.
                url = active
            } else {
                url = item.url
            }
            result.files.append(url)
            result.flags[url] = item.modified ?? item.created ?? .distantPast
        }
        return result
    }

    private func isDirectChild(_ path: String) -> Bool {
        (path as NSString).deletingLastPathComponent == folder.url?.standardizedFileURL.path
    }

    private func handleItemRemoved(path: String) {
        let files = presentation.files
        if case .localFile(let url) = fileState.currentActiveFile, url.filePath == path {
            let replacement = files.first { $0.filePath != path }
            fileState.setActiveFile(replacement.map { .localFile($0) })
        }
        deleteAIConversations(forLocalFileAtPath: path)
    }

    private func deleteAIConversations(forLocalFileAtPath path: String) {
        let url = URL(fileURLWithPath: path)
        Task.detached {
            let scope = AIConversationFileScope(
                kind: .localFile,
                id: url.absoluteString
            )
            do {
                try await PersistenceController.shared.aiConversationRepository
                    .deleteConversations(
                        forFileScope: scope
                    )
                await AIChatPreferences.shared.deleteFileAccessOverride(for: scope)
            } catch {
                localFilesProviderLogger.warning("Failed to delete AI conversations for removed local file \(path): \(error)")
            }
        }
    }
}
