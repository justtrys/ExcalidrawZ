//
//  LocalFolderProvider.swift
//  ExcalidrawZ
//
//  Created by Chocoford on 12/22/25.
//

import SwiftUI
import CoreData

struct LocalFoldersProvider<Content: View>: View {
    var content: (FetchedResults<LocalFolder>) -> Content
    init(
        @ViewBuilder content: @escaping (FetchedResults<LocalFolder>) -> Content
    ) {
        self.content = content
    }

    @FetchRequest(
        sortDescriptors: [
            SortDescriptor(\.rank, order: .forward),
            SortDescriptor(\.importedAt, order: .forward),
        ],
        predicate: NSPredicate(format: "parent == nil")
    )
    var folders: FetchedResults<LocalFolder>

    var body: some View {
        content(folders)
    }
}

// MARK: - Notification Names
extension Notification.Name {
    static let iCloudFileStatusDidChange = Notification.Name("iCloudFileStatusDidChange")
    static let iCloudFileDidStartDownloading = Notification.Name("iCloudFileDidStartDownloading")
    static let iCloudFileDidFinishDownloading = Notification.Name("iCloudFileDidFinishDownloading")
}
