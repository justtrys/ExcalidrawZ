#if os(macOS) && CODEX_DESKTOP
import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Attach only rendered pixels, never a source file path, EXIF location,
/// embedded drawing, animation, or any other original image metadata.
struct CodexImage: Identifiable, Sendable {
    static let limit = 4
    // Common ImageIO types can be identified even in a process where the
    // LaunchServices conformance database is unavailable.
    static let imageTypes: Set<String> = [UTType.png, .jpeg, .heic, .heif, .webP, .gif, .tiff, .bmp]
        .reduce(into:[]) { $0.insert($1.identifier) }
    static let byteLimit = 25 * 1024 * 1024
    let id = UUID()
    let name: String
    let png: Data
    var thumbnail: NSImage? { NSImage(data:png) }

    enum Source: Sendable {
        case file(URL), bytes(Data)
        var name: String {
            if case .file(let url) = self { return url.lastPathComponent }
            return "参考图片"
        }

        func load() async throws -> CodexImage {
            try Task.checkCancellation()
            switch self {
            case .file(let url):
                guard url.isFileURL else { throw CodexIssue.problem("请使用本地图片文件。") }
                let values = try url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
                guard values.isRegularFile == true, let size = values.fileSize, size <= CodexImage.byteLimit else {
                    throw CodexIssue.problem("每张图片最大 25 MB。")
                }
                let handle = try FileHandle(forReadingFrom:url)
                defer { try? handle.close() }
                return try CodexImage(data:handle.read(upToCount:CodexImage.byteLimit+1) ?? Data(),name:name)
            case .bytes(let data):
                return try CodexImage(data:data,name:name)
            }
        }
    }

    init(data: Data, name: String) throws {
        guard !data.isEmpty, data.count <= Self.byteLimit else {
            throw CodexIssue.problem("请选择大小不超过 25 MB 的图片。")
        }
        let invalid = CodexIssue.problem("图片无法解码。请使用 PNG、JPEG、HEIC 或 WebP 等静态图片。")
        guard let source = CGImageSourceCreateWithData(data as CFData,[kCGImageSourceShouldCache:false] as CFDictionary),
              let type = CGImageSourceGetType(source), Self.imageTypes.contains(type as String),
              let properties = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else { throw invalid }
        guard width <= 40_000, height <= 40_000, width * height <= 120_000_000 else {
            throw CodexIssue.problem("图片分辨率过高。请裁剪到需要的部分再试。")
        }
        for longest in [2048,1440,1024] {
            let settings: [CFString:Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceShouldCacheImmediately:true,
                kCGImageSourceThumbnailMaxPixelSize:longest
            ]
            guard let pixels = CGImageSourceCreateThumbnailAtIndex(source,0,settings as CFDictionary) else { throw invalid }
            let output = NSMutableData()
            guard let encoder = CGImageDestinationCreateWithData(output,UTType.png.identifier as CFString,1,nil) else { throw invalid }
            CGImageDestinationAddImage(encoder,pixels,nil)
            guard CGImageDestinationFinalize(encoder) else { throw invalid }
            if output.length <= 12_000_000 {
                self.name = name
                self.png = output as Data
                return
            }
        }
        throw CodexIssue.problem("图片压缩后仍过大，请裁剪后再试。")
    }

    @MainActor
    static func sources(from board: NSPasteboard) -> [Source] {
        let urls = board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL] ?? []
        let images = urls.filter { url in
            ["png","jpg","jpeg","heic","heif","webp","gif","tif","tiff","bmp"].contains(url.pathExtension.lowercased())
        }
        if !images.isEmpty { return images.map(Source.file) }
        guard urls.isEmpty else { return [] }
        let types = [NSPasteboard.PasteboardType.png,.tiff,.init(UTType.jpeg.identifier),
                     .init(UTType.heic.identifier),.init(UTType.webP.identifier)]
        return (board.pasteboardItems ?? []).compactMap { item in
            guard let type = item.availableType(from:types), let data = item.data(forType:type) else { return nil }
            return .bytes(data)
        }
    }

    /// SwiftUI delivers file drags on the whole composer. Prefer a file URL so
    /// the size check happens before reading the file into memory.
    static func source(from provider: NSItemProvider) async throws -> Source {
        let file = provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        let type = file ? UTType.fileURL.identifier : UTType.image.identifier
        return try await withCheckedThrowingContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier:type) { data, _ in
                if let data, file, let url = URL(dataRepresentation:data,relativeTo:nil), url.isFileURL {
                    continuation.resume(returning:.file(url))
                } else if let data, !file {
                    continuation.resume(returning:.bytes(data))
                } else {
                    continuation.resume(throwing:CodexIssue.problem("无法读取拖入的图片，请尝试粘贴或选择文件。"))
                }
            }
        }
    }
}
#endif
