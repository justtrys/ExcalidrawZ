#if os(macOS) && CODEX_DESKTOP
import SwiftUI
import UniformTypeIdentifiers

/// The welcome cards and enlarged examples use the real Excalidraw renderer.
/// This cache holds only the built-in examples. No document data is stored.
@MainActor
final class CodexGallery: ObservableObject {
    static let shared = CodexGallery()
    @Published private(set) var previews = [CodexPalette:[CodexStyle:CodexCanvas.Preview]]()
    @Published private(set) var error: String?

    func load(_ canvas: CodexCanvas?, palette: CodexPalette = .studio, styles: [CodexStyle] = CodexStyle.recipes) async {
        guard let canvas else { return }
        error = nil
        for style in styles where previews[palette]?[style] == nil {
            for attempt in 0..<4 {
                guard !Task.isCancelled else { return }
                do {
                    let preview = try await canvas.preview(style.exampleDiagram,style:style,palette:palette)
                    previews[palette,default:[:]][style] = preview
                    error = nil
                    break
                } catch {
                    if attempt == 3 { self.error = error.localizedDescription; return }
                    try? await Task.sleep(nanoseconds:600_000_000)
                }
            }
        }
    }
}

extension CodexStyle {
    var accent: Color {
        switch self {
        case .flow: Color(red:0.20,green:0.40,blue:0.84)
        case .architecture: Color(red:0.46,green:0.31,blue:0.80)
        case .mind: Color(red:0.07,green:0.55,blue:0.45)
        case .swimlane: Color(red:0.12,green:0.49,blue:0.66)
        case .timeline: Color(red:0.74,green:0.39,blue:0.1)
        case .sketch: Color(red:0.76,green:0.28,blue:0.45)
        case .auto: Color(red:0.35,green:0.30,blue:0.85)
        }
    }
}

struct CodexWelcome: View {
    @ObservedObject private var connection = CodexConnection.shared
    @ObservedObject private var gallery = CodexGallery.shared
    let canvas: CodexCanvas?
    let open: (CodexStyle) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                VStack(alignment:.leading,spacing:7) {
                    Text("想画点什么？").font(.system(size:23,weight:.bold))
                    Text("描述想法、粘贴图片，或框选画布上的图形继续修改。")
                        .foregroundStyle(.secondary).font(.callout).lineSpacing(2)
                        .fixedSize(horizontal:false,vertical:true)
                }.padding(.top,10)
                HStack {
                    Text("风格示例").font(.headline)
                    Spacer()
                    Button("浏览提示词") { open(.flow) }.buttonStyle(.link).font(.callout)
                }
                LazyVGrid(columns:[GridItem(.flexible(),spacing:10),GridItem(.flexible())],spacing:10) {
                    ForEach(CodexStyle.recipes) { style in
                        Button { open(style) } label: {
                            VStack(alignment:.leading,spacing:8) {
                                SwiftUI.Group {
                                    if let image = gallery.previews[connection.palette]?[style]?.image {
                                        Image(nsImage:image).resizable().scaledToFit().padding(6)
                                    } else {
                                        Image(systemName:style.symbol).font(.title).foregroundStyle(style.accent)
                                    }
                                }.frame(maxWidth:.infinity).frame(height:58)
                                    .background(.white,in:RoundedRectangle(cornerRadius:8))
                                HStack(spacing:5) {
                                    Image(systemName:style.symbol).foregroundStyle(style.accent)
                                    Text(style.title).fontWeight(.medium).lineLimit(1)
                                    Spacer(minLength:0)
                                    Image(systemName:"arrow.up.right").font(.caption2).foregroundStyle(.tertiary)
                                }.font(.callout).padding(.horizontal,3).padding(.bottom,3)
                            }.padding(6)
                                .background(.regularMaterial,in:RoundedRectangle(cornerRadius:13))
                                .overlay(RoundedRectangle(cornerRadius:13).stroke(.primary.opacity(0.065)))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).help(style.summary)
                    }
                }
                if let error = gallery.error {
                    Button("重新载入示例") { Task { await gallery.load(canvas,palette:connection.palette) } }
                        .buttonStyle(.link).font(.callout).help(error)
                }
            }.padding(15)
        }.task(id:(canvas?.fileID ?? "")+connection.palette.rawValue) { await gallery.load(canvas,palette:connection.palette) }
    }
}

struct CodexGallerySheet: View {
    @ObservedObject private var gallery = CodexGallery.shared
    @Environment(\.dismiss) private var dismiss
    @State var style: CodexStyle
    @State var palette: CodexPalette = .studio
    let canvas: CodexCanvas?
    let use: (CodexStyle,CodexPalette,String?) -> Void
    @State private var prompts = [CodexStyle:String]()

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Label("风格与提示词",systemImage:"square.grid.2x2").font(.title2.bold())
                Spacer()
                ForEach(CodexPalette.allCases) { choice in
                    Button { palette = choice } label: {
                        HStack(spacing:5) {
                            HStack(spacing:-2) {
                                ForEach(choice.samples,id:\.self) { hex in
                                    let rgb = Int(hex.dropFirst(),radix:16) ?? 0
                                    Circle().fill(Color(red:Double(rgb >> 16)/255,green:Double((rgb >> 8) & 255)/255,
                                                        blue:Double(rgb & 255)/255))
                                        .frame(width:10,height:10)
                                }
                            }
                            Text(choice.title).font(.callout)
                        }.padding(.horizontal,7).padding(.vertical,5)
                            .background(palette == choice ? Color.secondary.opacity(0.14) : .clear,
                                        in:RoundedRectangle(cornerRadius:7))
                    }.buttonStyle(.plain).help("预览" + choice.title)
                }
                Button { dismiss() } label: { Image(systemName:"xmark.circle.fill").font(.title2) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut(.cancelAction).help("关闭")
            }
            HStack(spacing:6) {
                ForEach(CodexStyle.recipes) { item in
                    Button { style = item } label: {
                        HStack(spacing:5) { Image(systemName:item.symbol); Text(item.title) }
                            .font(.callout.weight(.medium)).frame(maxWidth:.infinity).padding(.vertical,8)
                            .foregroundStyle(style == item ? Color.white : Color.primary)
                            .background(style == item ? item.accent : Color.secondary.opacity(0.09),
                                        in:RoundedRectangle(cornerRadius:9))
                    }.buttonStyle(.plain)
                }
            }
            SwiftUI.Group {
                if let preview = gallery.previews[palette]?[style] {
                    Image(nsImage:preview.image).resizable().scaledToFit().padding(18)
                } else if let error = gallery.error {
                    VStack {
                        Text(error).foregroundStyle(Color.black)
                        Button("重试") { Task { await gallery.load(canvas,palette:palette,styles:[style]) } }
                    }
                } else { ProgressView() }
            }.frame(maxWidth:.infinity).frame(height:259)
                .background(.white,in:RoundedRectangle(cornerRadius:14))
            HStack(spacing:6) {
                Text("示例提示词").font(.headline)
                Text("· " + style.summary).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("恢复示例") { prompts[style] = nil }.buttonStyle(.link).disabled(prompts[style] == nil)
            }
            TextField("编辑提示词",text:Binding(get:{ prompts[style] ?? style.example },set:{ prompts[style] = $0 }),
                      axis:.vertical)
                .textFieldStyle(.plain).font(.body).lineLimit(3...4).padding(10)
                .background(.background,in:RoundedRectangle(cornerRadius:9))
            HStack {
                Button("另存为 .excalidraw…") { gallery.previews[palette]?[style]?.save(name:style.title) }
                    .disabled(gallery.previews[palette]?[style] == nil)
                Spacer()
                Button("只用风格") { use(style,palette,nil); dismiss() }
                Button("填入提示词") { use(style,palette,prompts[style] ?? style.example); dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width:784)
            .task(id:[canvas?.fileID ?? "",style.rawValue,palette.rawValue]) { await gallery.load(canvas,palette:palette,styles:[style]) }
    }
}

extension CodexCanvas.Preview {
    @MainActor func save(name: String = "Codex") {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name + ".excalidraw"
        if let type = UTType(filenameExtension:"excalidraw") { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let target = panel.url else { return }
        do { try drawingData().write(to:target,options:.atomic) }
        catch { NSAlert(error:error).runModal() }
    }
}
#endif
