//
//  LocalFoldersView.swift
//  ExcalidrawZ
//
//  Created by Dove Zachary on 3/3/25.
//

import SwiftUI
import SwiftyAlert
import CoreData

import ChocofordUI

struct LocalFoldersView: View {
    @AppStorage("FolderStructureStyle") var folderStructStyle: FolderStructureStyle = .disclosureGroup

    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var fileState: FileState
    @EnvironmentObject private var sidebarDragState: ItemDragState

    @ObservedObject var folder: LocalFolder
    var sortField: ExcalidrawFileSortField
    var showFiles: Bool = true
    var onDeleteSelected: () -> Void

    @State private var showFolderNotFoundAlert = false
    @State private var folderNotFoundMessage = ""
        
    var isSelectedBinding: Binding<Bool> {
        Binding {
            (
            fileState.currentActiveGroup == .localFolder(folder) &&
            fileState.currentActiveFile == nil
            )
        } set: { val in
            DispatchQueue.main.async {
                if val {
                    // Check if folder path exists using shared method
                    switch folder.checkPathExists() {
                    case .success:
                        // Path exists, set as active
                        fileState.currentActiveGroup = .localFolder(folder)
                        fileState.setActiveFile(nil)
                    case .failure(let error):
                        // Path doesn't exist, show alert
                        folderNotFoundMessage = error.message
                        showFolderNotFoundAlert = true
                    }
                }
            }
        }
    }
    
    @State private var isExpanded = false
    
    var body: some View {
        ZStack {
            if #available(macOS 13.0, *), folderStructStyle == .disclosureGroup {
                diclsureGroupView()
            } else {
                treeView()
            }
        }
        .animation(.smooth, value: folderStructStyle)
        .alert("Folder Not Found", isPresented: $showFolderNotFoundAlert) {
            LocalFolderMenuProvider(folder: folder) { trigger in
                Button(.localizable(.sidebarLocalFolderRowContextMenuRemoveObservation), role: .destructive) {
                    trigger.onToggleRemoveObservation()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(folderNotFoundMessage)
        }
    }
    
    var dragItemURL: URL? {
        if case .localFile(let url) = sidebarDragState.currentDragItem {
           url
       } else if case .localFolder(let folderID) = sidebarDragState.currentDragItem {
           (viewContext.object(with: folderID) as? LocalFolder)?.url
       } else {
           nil
       }
    }
    
    var canDrop: Bool {
        if let dragItemURL,
           dragItemURL.deletingLastPathComponent() != folder.url,
           folder.url?.filePath.hasPrefix(dragItemURL.filePath) == false {
            return true
        } else if case .file = sidebarDragState.currentDragItem {
            return true
        } else if case .group = sidebarDragState.currentDragItem {
            return true
        } else if case .collaborationFile = sidebarDragState.currentDragItem {
            return true
        } else if case .temporaryFile = sidebarDragState.currentDragItem {
            return true
        }
        return false
    }
    
    var canDropToFolder: Bool {
        sidebarDragState.currentDropGroupTarget == .exact(.localFolder(folder.objectID)) && canDrop
    }
    
    var canDropBelowFoler: Bool {
        sidebarDragState.currentDropGroupTarget == .below(.localFolder(folder.objectID)) && canDrop
    }
    
    
    @available(macOS 13.0, *)
    @ViewBuilder
    private func diclsureGroupView() -> some View {
        SelectableDisclosureGroup(
            isSelected: isSelectedBinding,
            isExpanded: $isExpanded
        ) {
            if isExpanded {
                LocalFolderContents(folder: folder, sortField: sortField) { children, files, flags in
                    ForEach(children) { child in
                        LocalFoldersView(folder: child, sortField: sortField, showFiles: showFiles) {
                            handleSelectedDeletion(child)
                        }
                    }
                    if showFiles {
                        LocalFileRows(folder: folder, files: files, updateFlags: flags)
                    }
                }
            }
        } label: {
            LocalFolderRowView(
                folder: folder,
                onDelete: onDeleteSelected
            )
            .id(SidebarGroupScrollTarget.localFolder(folder.objectID))
            .modifier(LocalFolderDragModifier(folder: folder))
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                fileState.expandToGroup(folder.objectID)
            })
        }
        .extraLabelStyle { content in
            content
                .modifier(
                    LocalFolderContextMenuModifier(
                        folder: folder,
                        canExpand: true,
                    )
                )
                .modifier(
                    LocalFolderDropModifier(folder: folder) { .exact($0) }
                )
                .foregroundStyle(
                    canDropToFolder || canDropBelowFoler
                    ? AnyShapeStyle(Color.white)
                    : AnyShapeStyle(HierarchicalShapeStyle.primary)
                )
                .background {
                    if canDropToFolder || canDropBelowFoler && !isExpanded {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color.accentColor)
                    } else if canDropBelowFoler && isExpanded {
                        UnevenRoundedRectangle(
                            cornerRadii: .init(
                                topLeading: 12,
                                bottomLeading: 0,
                                bottomTrailing: 0,
                                topTrailing: 12
                            )
                        )
                        .fill(Color.accentColor)
                    }
                }
        }
        .disclosureGroupIndicatorVisibility(.visible)
        .onReceive(NotificationCenter.default.publisher(for: .shouldExpandGroup)) { notification in
            guard let targetGroupID = notification.object as? NSManagedObjectID,
                  targetGroupID == self.folder.objectID else { return }
            withAnimation(.smooth(duration: 0.2)) {
                self.isExpanded = true
            }
        }
        .background {
            if canDropBelowFoler {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.accentColor.opacity(0.2))
            }
        }
    }
    
    @ViewBuilder
    private func treeView() -> some View {
        LocalFolderContents(folder: folder, sortField: sortField) { children, _, _ in
            TreeStructureView(children: children, paddingLeading: 6) {
                LocalFolderRowView(folder: folder, onDelete: onDeleteSelected)
                    .id(SidebarGroupScrollTarget.localFolder(folder.objectID))
                    .modifier(LocalFolderDragModifier(folder: folder))
                    .modifier(LocalFolderContextMenuModifier(folder: folder, canExpand: true))
            } childView: { child in
                LocalFoldersView(folder: child, sortField: sortField, showFiles: showFiles) {
                    handleSelectedDeletion(child)
                }
            }
        }
    }

    private func handleSelectedDeletion(_ child: LocalFolder) {
        if fileState.currentActiveGroup == .localFolder(child) {
            fileState.currentActiveGroup = .localFolder(folder)
        }
    }
}

/// Keep both the fetched-results controller and file subscriptions out of a
/// collapsed row. The two sections consume the same background enumeration.
private struct LocalFolderContents<Content: View>: View {
    @FetchRequest private var children: FetchedResults<LocalFolder>
    let folder: LocalFolder
    let sortField: ExcalidrawFileSortField
    let content: (FetchedResults<LocalFolder>, [URL], [URL: Date]) -> Content

    init(folder: LocalFolder, sortField: ExcalidrawFileSortField,
         @ViewBuilder content: @escaping (FetchedResults<LocalFolder>, [URL], [URL: Date]) -> Content) {
        self.folder = folder
        self.sortField = sortField
        self.content = content
        _children = FetchRequest(
            sortDescriptors: [
                NSSortDescriptor(keyPath: \LocalFolder.rank, ascending: true),
                NSSortDescriptor(keyPath: \LocalFolder.filePath, ascending: true)
            ],
            predicate: NSPredicate(format: "parent == %@", folder)
        )
    }

    var body: some View {
        LocalFilesProvider(folder: folder, sortField: sortField) { files, flags in
            content(children, files, flags)
        }
    }
}
