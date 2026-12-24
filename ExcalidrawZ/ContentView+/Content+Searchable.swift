//
//  Content+Searchable.swift
//  ExcalidrawZ
//
//  Created by Dove Zachary on 3/25/25.
//

import SwiftUI
import SwiftyAlert
import CoreData

import ChocofordUI
import SFSafeSymbols

struct ExcalidrawSearchEnvrionmentKey: EnvironmentKey {
    static let defaultValue: SearchExcalidrawAction = SearchExcalidrawAction(isSearchPresented: .constant(false))
}

extension EnvironmentValues {
    var searchExcalidrawAction: SearchExcalidrawAction {
        get { self[ExcalidrawSearchEnvrionmentKey.self] }
        set { self[ExcalidrawSearchEnvrionmentKey.self] = newValue }
    }
}

struct SearchExcalidrawAction {
    @Binding var isSearchPresented: Bool
    
    func callAsFunction() {
        isSearchPresented.toggle()
    }
}


struct SearchableModifier: ViewModifier {
    @EnvironmentObject private var fileState: FileState
    
    @State private var isSearchSheetPresented = false
    
    func body(content: Content) -> some View {
        content
            .background {
                Button {
                    isSearchSheetPresented.toggle()
                } label: { }
                    .opacity(0.01)
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                Button {
                    isSearchSheetPresented.toggle()
                } label: { }
                    .opacity(0.01)
                    .keyboardShortcut("f", modifiers: fileState.currentActiveFile == nil ? [.command] : [.command, .shift])
                
                if #available(macOS 14.0, *) { } else {
                    Button {
                        isSearchSheetPresented = false
                    } label: { }
                        .opacity(0.01)
                        .keyboardShortcut(.escape)
                }
            }
            .sheet(isPresented: $isSearchSheetPresented) {
                SerachContent(source: .sheet) {
                    isSearchSheetPresented = false
                }
                .padding(10)
                .swiftyAlert()
#if os(macOS)
                .frame(width: 500, height: 400)
#endif
            }
            .environment(
                \.searchExcalidrawAction,
                 SearchExcalidrawAction(isSearchPresented: $isSearchSheetPresented)
            )
    }
}

struct SearchResultsProvider: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.alertToast) private var alertToast
    
    var searchText: String
    var content: ([FileState.ActiveFile]) -> AnyView
    
    init<Content: View>(
        searchText: String,
        @ViewBuilder content: @escaping ([FileState.ActiveFile]) -> Content
    ) {
        self.searchText = searchText
        self.content = { files in
            AnyView(content(files))
        }
    }
    
    @State private var searchResults: [FileState.ActiveFile] = []
        
    var body: some View {
        content(searchResults)
            .task(id: searchText) {
                do {
                    let results = try await DrawingSearch.fetch(searchText, in: viewContext)
                    withAnimation(.smooth) {
                        searchResults = results.files.map { .file($0) }
                            + results.local.map { .localFile($0) }
                            + results.collaborations.map { .collaborationFile($0) }
                    }
                } catch is CancellationError {
                    return
                } catch {
                    if !Task.isCancelled { alertToast(error) }
                }
            }
    }
}

private struct DrawingSearch {
    let files: [File]
    let local: [URL]
    let collaborations: [CollaborationFile]

    @MainActor
    static func fetch(_ query: String, in context: NSManagedObjectContext) async throws -> DrawingSearch {
        if !query.isEmpty { try await Task.sleep(nanoseconds: 160_000_000) }
        let roots = try LinkedDrawingIndex.roots(in: context)
        let snapshot = await LinkedDrawingIndex.shared.snapshot(for: roots)
        try Task.checkCancellation()
        let local = await snapshot.matches(query)
        try Task.checkCancellation()

        let files = NSFetchRequest<File>(entityName: "File")
        let rooms = NSFetchRequest<CollaborationFile>(entityName: "CollaborationFile")
        if !query.isEmpty {
            let predicate = NSPredicate(format: "name contains %@", query)
            files.predicate = predicate
            rooms.predicate = predicate
        }
        return try DrawingSearch(files: context.fetch(files), local: local, collaborations: context.fetch(rooms))
    }
}

struct SerachContent: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.alertToast) private var alertToast
    
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var fileState: FileState
    
    enum Source {
        case normal
        case sheet
    }
    
    var withDismissButton: Bool
    var source: Source
    var dismiss: () -> Void
    
    init(
        withDismissButton: Bool = true,
        source: Source,
        dismissAction: @escaping () -> Void
    ) {
        self.withDismissButton = withDismissButton
        self.source = source
        self.dismiss = dismissAction
    }
    
    @State private var searchText = ""
    
    @State private var searchFiles: [File] = []
    @State private var searchFilesPath: [String] = []
    @State private var searchCollaborationFiles: [CollaborationFile] = []
    @State private var searchLocalFiles: [URL] = []
    
#if canImport(AppKit)
    @State private var keyMonitor: Any?
#endif
    @State private var selectionIndex: Int?
    
    @FocusState private var isFocused: Bool
#if os(iOS)
    let tapSelectCount = 1
#elseif os(macOS)
    let tapSelectCount = 1
#endif
    
    var body: some View {
        VStack(spacing: 0) {
            TextField(
                "",
                text: $searchText,
                prompt: Text(.localizable(.searchFieldPropmtText))
            )
            .textFieldStyle(SearchTextFieldStyle())
            .focused($isFocused)
            .submitLabel(.go)
            .onSubmit {
                guard let selectionIndex else { return }
                onSelect(selectionIndex)
            }
            .overlay(alignment: .trailing) {
                if withDismissButton {
                    Button {
                        dismiss()
                    } label: {
                        Label(.localizable(.generalButtonCancel), systemSymbol: .xmarkCircleFill)
                            .labelStyle(.iconOnly)
                            .foregroundStyle(.secondary)
                            .padding()
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.escape)
                    .padding(.trailing, {
                        if #available(macOS 26.0, iOS 26.0, *) {
                            0
                        } else {
                            20
                        }
                    }())
                }
            }

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                        collaborationFilesSection()
                        
                        filesSection()
                        
                        localFilesSection()
                    }
                    .padding()
                }
                .watch(value: selectionIndex) { newValue in
                    if let newValue {
                        withAnimation {
                            if newValue < searchCollaborationFiles.count {
                                proxy.scrollTo(searchCollaborationFiles[newValue])
                            } else if newValue < searchCollaborationFiles.count + searchFiles.count {
                                proxy.scrollTo(searchFiles[newValue - searchCollaborationFiles.count])
                            } else if newValue < searchCollaborationFiles.count + searchFiles.count + searchLocalFiles.count {
                                proxy.scrollTo(searchLocalFiles[newValue - searchCollaborationFiles.count - searchFiles.count])
                            }
                        }
                    }
                }
            }
        }
        .task(id: searchText) {
            selectionIndex = nil
            do {
                let results = try await DrawingSearch.fetch(searchText, in: viewContext)
                selectionIndex = nil
                searchFiles = results.files
                searchLocalFiles = results.local
                searchCollaborationFiles = results.collaborations
                searchFilesPath = results.files.map { getFileGroupPath(file: $0) }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { alertToast(error) }
            }
        }
#if canImport(AppKit)
        .onAppear {
            guard keyMonitor == nil else { return }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { nsevent in
                guard isFocused else { return nsevent }
                let maxIndex = searchFiles.count + searchCollaborationFiles.count + searchLocalFiles.count - 1
                guard maxIndex >= 0 else { return nsevent }
                if nsevent.keyCode == 125 { // arrow down
                    selectionIndex = min(maxIndex, (selectionIndex ?? -1) + 1)
                } else if nsevent.keyCode == 126 { // arrow up
                    if selectionIndex == 0 {
                        selectionIndex = nil
                    } else if let selectionIndex {
                        self.selectionIndex = max(selectionIndex - 1, 0)
                    }
                }
                return nsevent
            }
            isFocused = true
        }
#endif
        .onDisappear {
            selectionIndex = nil
#if canImport(AppKit)
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
#endif
        }
    }
    
    @ViewBuilder
    private func collaborationFilesSection() -> some View {
        if !searchCollaborationFiles.isEmpty {
            searchResultSection(.localizable(.searchResultsSectionCollaborationFilesTitle)) {
                ForEach(Array(searchCollaborationFiles.enumerated()), id: \.element) { i, room in
                    SwiftUI.Group {
#if canImport(AppKit)
                        SearchItemRow(
                            image: NSWorkspace.shared.icon(for: .excalidrawFile),
                            title: room.name ?? String(localizable: .generalUntitled),
                            subtitle: room.updatedAt?.formatted() ?? "",
                            isSelected: selectionIndex == i
                        )
#elseif canImport(UIKit)
                        SearchItemRow(
                            image: UIImage.icon(for: .excalidrawFile),
                            title: room.name ?? String(localizable: .generalUntitled),
                            subtitle: room.updatedAt?.formatted() ?? "",
                            isSelected: selectionIndex == i
                        )
#endif
                    }
                    .onTapGesture(count: tapSelectCount) {
                        dismiss()
                        if let limit = store.collaborationRoomLimits,
                           fileState.collaboratingFiles.count >= limit,
                           !fileState.collaboratingFiles.contains(room) {
                            store.togglePaywall(reason: .roomLimit)
                        } else {
                            fileState.setActiveFile(.collaborationFile(room))
                        }
                    }
                }
            }
        }
    }
    
    @ViewBuilder
    private func filesSection() -> some View {
        if !searchFiles.isEmpty {
            searchResultSection(.localizable(.searchResultsSectionFilesTitle)) {
                ForEach(Array(searchFiles.enumerated()), id: \.element) { i, file in
                    SwiftUI.Group {
#if canImport(AppKit)
                        SearchItemRow(
                            image: NSWorkspace.shared.icon(for: .excalidrawFile),
                            title: file.name ?? String(localizable: .generalUntitled),
                            subtitle: searchFilesPath[i],
                            isSelected: selectionIndex == i + searchCollaborationFiles.count
                        )
#elseif canImport(UIKit)
                        SearchItemRow(
                            image: UIImage.icon(for: .excalidrawFile),
                            title: file.name ?? String(localizable: .generalUntitled),
                            subtitle: searchFilesPath[i],
                            isSelected: selectionIndex == i + searchCollaborationFiles.count
                        )
#endif
                    }
                    .onTapGesture(count: tapSelectCount) {
                        fileState.setActiveFile(.file(file))
                        dismiss()
                    }
                }
            }
        }
    }
    
    @ViewBuilder
    private func localFilesSection() -> some View {
        if !searchLocalFiles.isEmpty {
            searchResultSection(.localizable(.searchResultsSectionLocalFilesTitle)) {
                ForEach(Array(searchLocalFiles.enumerated()), id: \.element) { i, file in
                    SwiftUI.Group {
#if canImport(AppKit)
                        SearchItemRow(
                            image: NSWorkspace.shared.icon(forFile: file.filePath),
                            title: file.deletingPathExtension().lastPathComponent,
                            subtitle: file.filePath,
                            isSelected: selectionIndex == i + searchCollaborationFiles.count + searchFiles.count
                        )
#elseif canImport(UIKit)
                        SearchItemRow(
                            image: UIImage.icon(forFileURL: file),
                            title: file.deletingPathExtension().lastPathComponent,
                            subtitle: file.filePath,
                            isSelected: selectionIndex == i + searchCollaborationFiles.count + searchFiles.count
                        )
#endif
                    }
                    .onTapGesture(count: tapSelectCount) {
                        fileState.setActiveFile(.localFile(file))
                        dismiss()
                    }
                }
            }
        }
    }
    
    
    @ViewBuilder
    private func searchResultSection<Content: View>(
        _ header: LocalizedStringKey,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Section {
            content()
        } header: {
            HStack {
                Text(header)
                Spacer()
            }
            .font(.headline)
            .padding(4)
            .apply{ content in
                if #available(macOS 26.0, iOS 26.0, *), source == .normal {
                    content
                        .background(Color.textBackgroundColor)
                } else {
                    content
                        .background(.background)
#if canImport(AppKit)
                        .visualEffect(material: .sheet)
#endif
                }
            }
        }
    }
    
    private func getFileGroupPath(file: File) -> String {
        if file.inTrash {
            return "In Trash..."
        }
        var tree: [Group] = []
        var group: Group? = file.group
        if let group {
            tree.insert(group, at: 0)
        }
        var depth = 0
        while let parent = group?.parent, depth < 10 {
            tree.insert(parent, at: 0)
            group = parent
            depth += 1
        }
        return tree.map{ $0.name ?? String(localizable: .generalUntitled) }.joined(separator: " > ")
    }
    
    private func onSelect(_ index: Int) {
        guard index >= 0 else { return }
        if index < searchCollaborationFiles.count {
            let file = searchCollaborationFiles[index]
            fileState.setActiveFile(.collaborationFile(file))
            dismiss()
        } else if index < searchCollaborationFiles.count + searchFiles.count {
            let file = searchFiles[index - searchCollaborationFiles.count]
            fileState.setActiveFile(.file(file))
            dismiss()
        } else if index < searchCollaborationFiles.count + searchFiles.count + searchLocalFiles.count {
            let file = searchLocalFiles[index - searchCollaborationFiles.count - searchFiles.count]
            fileState.setActiveFile(.localFile(file))
            dismiss()
        }
    }
}

fileprivate struct SearchTextFieldStyle: TextFieldStyle {
    @FocusState private var isFocused: Bool
    
    public func _body(configuration: TextField<Self._Label>) -> some View {
        HStack {
            Image(systemSymbol: .magnifyingglass)
            
            configuration
                .focused($isFocused)
                .textFieldStyle(.plain)
        }
        .padding(10)
    }
}

fileprivate struct SearchItemRow: View {
    
#if canImport(AppKit)
    typealias PlatformImage = NSImage
#elseif canImport(UIKit)
    typealias PlatformImage = UIImage
#endif
    
    var image: PlatformImage?
    var title: String
    var subtitle: String
    var isSelected: Bool
    
    init(
        image: PlatformImage?,
        title: String,
        subtitle: String,
        isSelected: Bool
    ) {
        self.image = image
        self.title = title
        self.subtitle = subtitle
        self.isSelected = isSelected
    }
    
    @State private var isHovered = false

    private var icon: Image {
        if let image {
            return Image(platformImage: image)
        } else if #available(macOS 15.0, iOS 18.0, *) {
            return Image(systemSymbol: .document)
        } else {
            return Image(systemSymbol: .doc)
        }
    }
    
    var body: some View {
        HStack(spacing: 10) {
            icon
                .resizable()
                .scaledToFit()
                .frame(width: 32, height: 40)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(subtitle).font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .background {
            if isHovered {
                RoundedRectangle(cornerRadius: 8)
                    .fill(.regularMaterial)
            }
            if isSelected {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.accentColor, lineWidth: 2)
            }
        }
        .onHover { isHovered in
            withAnimation {
                self.isHovered = isHovered
            }
        }
    }
}
