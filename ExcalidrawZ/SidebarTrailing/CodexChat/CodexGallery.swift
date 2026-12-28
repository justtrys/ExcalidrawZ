#if os(macOS) && CODEX_DESKTOP
import SwiftUI
import UniformTypeIdentifiers

import ImageIO

/// The welcome grid never enumerates or renders the active document. Each
/// palette has one contact sheet generated from the real editor by --thumbnails.
@MainActor
final class CodexGallery: ObservableObject {
    static let shared = CodexGallery()
    @Published private(set) var thumbnails = [CodexPalette: [CodexStyle: NSImage]]()
    @Published private(set) var directorExample: NSImage?

    // Cache only the rendered example, never its reusable insertion IDs or
    // any content from a user's file. The editor can still be loading on open.
    func loadDirectorExample(on canvas: CodexCanvas) async {
        guard directorExample == nil, let graph = try? CodexDirector.compose(CodexDirector.example) else { return }
        for _ in 0..<8 {
            guard !Task.isCancelled, directorExample == nil else { return }
            if let result = try? await canvas.explainerPreview(graph,palette:.studio) {
                if !Task.isCancelled { directorExample = result.image }
                return
            }
            try? await Task.sleep(nanoseconds:300_000_000)
        }
    }

    func loadThumbnails(_ palette: CodexPalette) async {
        guard thumbnails[palette] == nil,
              let url = Bundle.main.url(forResource: "recipes-" + palette.rawValue, withExtension: "jpg") else { return }
        let images = await Self.decode(url)
        guard !Task.isCancelled, thumbnails[palette] == nil else { return }
        thumbnails[palette] = images.mapValues { NSImage(cgImage: $0, size: NSSize(width: 180, height: 90)) }
    }

    private nonisolated static func decode(_ url: URL) async -> [CodexStyle: CGImage] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let sheet = CGImageSourceCreateImageAtIndex(source, 0,
                [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              sheet.width == 360, sheet.height == 180 * CodexStyle.recipes.count else { return [:] }
        var images: [CodexStyle: CGImage] = [:]
        for (index, style) in CodexStyle.recipes.enumerated() {
            images[style] = sheet.cropping(to: CGRect(x: 0, y: index * 180, width: 360, height: 180))
        }
        return images
    }

    struct Key: Hashable {
        let style: CodexStyle
        let palette: CodexPalette
        var explainer = false
    }

    // Keep only three full-sized built-in previews. A presented sheet retains
    // its own preview if other windows subsequently evict the cache entry.
    private var recent: [(Key, CodexCanvas.Preview)] = []

    func cached(_ key: Key) -> CodexCanvas.Preview? {
        recent.first(where: { $0.0 == key })?.1
    }

    func render(_ key: Key, canvas: CodexCanvas) async throws -> CodexCanvas.Preview {
        if let preview = cached(key) { return preview }
        let preview: CodexCanvas.Preview
        if key.explainer {
            preview = try await canvas.explainerPreview(CodexExplainer.example(key.style),palette:key.palette)
        } else {
            preview = try await canvas.preview(key.style.exampleDiagram,style:key.style,palette:key.palette)
        }
        try Task.checkCancellation()
        recent.removeAll { $0.0 == key }
        recent.insert((key, preview), at: 0)
        if recent.count > 3 { recent.removeLast() }
        return preview
    }
}

extension CodexStyle {
    var accent: Color {
        switch self {
        case .paper: Color(red:0.40,green:0.30,blue:0.78)
        case .experiment: Color(red:0.19,green:0.38,blue:0.63)
        case .platform: Color(red:0.14,green:0.26,blue:0.45)
        case .dataflow: Color(red:0.03,green:0.47,blue:0.41)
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
    let template: CodexTemplate
    let open: (CodexTemplate) -> Void
    @State private var dense = true
    private var styles: [CodexStyle] { dense ? CodexStyle.triptychs : CodexStyle.essentials }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                VStack(alignment:.leading,spacing:7) {
                    Text(template == .blank ? "写下你的想法" : "想画点什么？")
                        .font(.system(size:23,weight:.bold))
                    Text(template.isBlank || template == .explainer ? template.summary :
                         "描述想法、粘贴图片，或框选画布上的图形继续修改。")
                        .foregroundStyle(.secondary).font(.callout).lineSpacing(2)
                        .fixedSize(horizontal:false,vertical:true)
                }.padding(.top,10)
                Button { open(.explainer) } label: {
                    HStack(spacing:9) {
                        Image(systemName:CodexTemplate.explainer.symbol).font(.title3)
                        VStack(alignment:.leading,spacing:3) {
                            Text("技术讲解").font(.headline)
                            Text("从一个问题开始，查看五种构图").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName:"chevron.right")
                    }.padding(11).background(CodexStyle.auto.accent.opacity(0.08),in:RoundedRectangle(cornerRadius:11))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                Picker("风格示例",selection:$dense) {
                    Text("三段式架构").tag(true)
                    Text("常用图形").tag(false)
                }.labelsHidden().pickerStyle(.segmented)
                HStack {
                    Text(dense ? "高密度模板" : "常用模板").font(.headline)
                    Spacer()
                    Button("浏览提示词") { open(.styled(dense ? .paper : .flow)) }.buttonStyle(.link).font(.callout)
                }
                LazyVGrid(columns:[GridItem(.flexible(),spacing:10),GridItem(.flexible())],spacing:10) {
                    ForEach(styles) { style in
                        Button { open(.styled(style)) } label: {
                            VStack(alignment:.leading,spacing:8) {
                                SwiftUI.Group {
                                    if let image = gallery.thumbnails[connection.palette]?[style] {
                                        Image(nsImage:image).resizable().scaledToFit().padding(6)
                                    } else {
                                        Image(systemName:style.symbol).font(.title).foregroundStyle(style.accent)
                                    }
                                }.frame(maxWidth:.infinity).frame(height:dense ? 75 : 58)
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
            }.padding(15)
        }.task(id: connection.palette) {
            await gallery.loadThumbnails(connection.palette)
        }
    }
}

struct CodexGallerySheet: View {
    private let gallery = CodexGallery.shared
    @Environment(\.dismiss) private var dismiss
    private enum Category { case blank, explainer, dense, essentials }
    @State private var template: CodexTemplate
    @State private var palette: CodexPalette
    @State private var blankDraft = ""
    @State private var blankFocused = false
    @State private var blankHeight: CGFloat = 46
    @State private var blankChoice: CodexTemplate
    let canvas: CodexCanvas?
    let use: (CodexTemplate,CodexPalette,String?) -> Void

    init(template: CodexTemplate, palette: CodexPalette = .studio, canvas: CodexCanvas?,
         use: @escaping (CodexTemplate,CodexPalette,String?) -> Void) {
        let starting: CodexTemplate = template == .director ? .explainer : (template == .styled(.auto) ? .blank : template)
        _template = State(initialValue: starting)
        _palette = State(initialValue: palette)
        _blankChoice = State(initialValue: starting.isBlank ? starting : .blank)
        self.canvas = canvas
        self.use = use
    }

    @State private var lesson: CodexStyle = .flow
    private var explaining: Bool { template == .explainer }
    private var style: CodexStyle { explaining ? lesson : template.style }
    private var dense: Bool { !explaining && style.isTriptych }
    private var sampleTitle: String { explaining ? CodexExplainer.title(style) : style.title }
    private var promptKey: String { explaining ? "explainer/" + style.id : style.id }
    @State private var prompts = [String:String]()
    @State private var subject = ""
    @State private var enlarged = false
    private var styles: [CodexStyle] { style.isTriptych ? CodexStyle.triptychs : CodexStyle.essentials }
    private var currentPrompt: String { prompts[promptKey] ?? (explaining ? CodexExplainer.examplePrompt(style) : style.example) }
    @State private var full: (CodexGallery.Key, CodexCanvas.Preview)?
    @State private var error: String?
    @State private var retry = 0
    private var key: CodexGallery.Key { .init(style:style,palette:palette,explainer:explaining) }
    private var preview: CodexCanvas.Preview? {
        full?.0 == key ? full?.1 : gallery.cached(key)
    }

    private func loadPreview() async {
        error = nil
        guard !template.isBlank else { return }
        guard let canvas else {
            error = "请先打开一个本地画布。"
            return
        }
        let requested = key
        do {
            // Do not render intermediate choices while scrubbing the picker.
            if gallery.cached(requested) == nil { try await Task.sleep(nanoseconds: 90_000_000) }
            let image = try await gallery.render(requested, canvas: canvas)
            try Task.checkCancellation()
            full = (requested, image)
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
    private var category: Binding<Category> {
        Binding(get:{
            template.isBlank ? .blank : (explaining ? .explainer : (dense ? .dense : .essentials))
        }, set:{ next in
            switch next {
            case .blank: template = blankChoice
            case .explainer: template = .explainer
            case .dense: template = .styled(.paper)
            case .essentials: template = .styled(.flow)
            }
        })
    }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Label("风格与提示词",systemImage:"square.grid.2x2").font(.title2.bold())
                Spacer()
                if !template.isBlank { palettePicker }
                Button { dismiss() } label: { Image(systemName:"xmark.circle.fill").font(.title2) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut(.cancelAction).help("关闭")
            }
            HStack(spacing:6) {
                Picker("模板分类",selection:category) {
                    Text("空白模板").tag(Category.blank)
                    Text("技术讲解").tag(Category.explainer)
                    Text("三段式").tag(Category.dense)
                    Text("常用").tag(Category.essentials)
                }.labelsHidden().pickerStyle(.segmented).frame(width:282).padding(.trailing,5)
                if explaining {
                    Picker("示例构图",selection:$lesson) {
                        ForEach(CodexExplainer.layouts) { item in
                            Text(CodexExplainer.title(item)).tag(item)
                        }
                    }.labelsHidden().pickerStyle(.segmented)
                } else if !template.isBlank {
                    ForEach(styles) { item in
                        Button { template = .styled(item) } label: {
                            HStack(spacing:4) { Image(systemName:item.symbol); Text(item.title).lineLimit(1) }
                                .font(.callout.weight(.medium)).frame(maxWidth:.infinity).padding(.vertical,8)
                                .foregroundStyle(style == item ? Color.white : Color.primary)
                                .background(style == item ? item.accent : Color.secondary.opacity(0.09),
                                            in:RoundedRectangle(cornerRadius:9))
                        }.buttonStyle(.plain)
                    }
                }
            }
            if template.isBlank { blankEditor }
            else { recipeEditor }
        }.padding(20).frame(width:874)
            .sheet(isPresented:$enlarged) {
                if let preview { CodexPreviewSheet(image:preview.image,save:{ preview.save(name:sampleTitle) }) }
            }
            .task(id:[canvas?.fileID ?? "",template.id,style.id,palette.rawValue,String(retry)]) { await loadPreview() }
    }

    private var palettePicker: some View {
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
    }

    private var blankEditor: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:12) {
                outputChoice(.blank, title:"原文直发")
                outputChoice(.drawing, title:"生成可编辑图")
            }
            HStack {
                Text("自定义提示词").font(.headline)
                Text("可留空").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Text("\(blankDraft.count) / 8,000").monospacedDigit().foregroundStyle(.secondary)
                Button("清空") { blankDraft = "" }.buttonStyle(.link).disabled(blankDraft.isEmpty)
            }
            ZStack(alignment:.topLeading) {
                if blankDraft.isEmpty {
                    Text("在这里写自己的提示词，或直接回到聊天框输入。")
                        .font(.system(size:14)).foregroundStyle(.secondary).padding(.top,2)
                        .allowsHitTesting(false)
                }
                CodexPromptEditor(text:$blankDraft, focused:$blankFocused, height:$blankHeight,
                                  addImages:nil, submit:useBlank, accessibilityLabel:"自定义提示词")
            }.frame(height:216).padding(12)
                .background(.background,in:RoundedRectangle(cornerRadius:11))
                .overlay(RoundedRectangle(cornerRadius:11).stroke(.secondary.opacity(0.2)))
            HStack(spacing:10) {
                Label("保留手写草稿和附件，移除刚填入且未修改的示例。",systemImage:"info.circle")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("复制提示词") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(blankDraft,forType:.string)
                }.disabled(blankDraft.isEmpty)
                Button(blankIsEmpty ? "使用" + template.title : "填入聊天框", action:useBlank)
                    .keyboardShortcut(.defaultAction).disabled(blankDraft.count > 8000)
            }
        }.padding(.top,5)
    }

    private var blankIsEmpty: Bool { blankDraft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }

    private func useBlank() {
        guard template.isBlank, blankDraft.count <= 8000 else { return }
        use(template, palette, blankIsEmpty ? nil : blankDraft)
        dismiss()
    }

    private func outputChoice(_ item: CodexTemplate, title: String) -> some View {
        let selected = template == item
        let accent = CodexStyle.auto.accent
        return Button {
            template = item
            blankChoice = item
        } label: {
            HStack(alignment:.top,spacing:11) {
                Image(systemName:item.symbol).font(.title2).foregroundStyle(accent)
                    .frame(width:32,height:32).background(accent.opacity(0.10),in:RoundedRectangle(cornerRadius:8))
                VStack(alignment:.leading,spacing:6) {
                    Text(title).font(.headline)
                    Text(item.summary).font(.callout).foregroundStyle(.secondary)
                        .lineSpacing(2).multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                }.frame(maxWidth:.infinity,alignment:.leading)
                Image(systemName:selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? accent : Color.secondary.opacity(0.5))
            }.padding(14).frame(maxWidth:.infinity,minHeight:93,alignment:.topLeading)
                .background(selected ? accent.opacity(0.07) : Color.secondary.opacity(0.05),
                            in:RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).stroke(selected ? accent : Color.secondary.opacity(0.15)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var recipeEditor: some View {
        SwiftUI.Group {
            if let preview {
                Button { enlarged = true } label: {
                    Image(nsImage:preview.image).resizable().scaledToFit().padding(13)
                }.buttonStyle(.plain).help("放大查看可编辑样例")
            } else if let error {
                VStack {
                    Text(error).foregroundStyle(Color.black)
                    Button("重试") { retry &+= 1 }
                }
            } else { ProgressView() }
        }.frame(maxWidth:.infinity).frame(height:dense ? 323 : 294)
            .background(.white,in:RoundedRectangle(cornerRadius:14))
            .overlay(alignment:.bottomTrailing) {
                Button { enlarged = true } label: {
                    Image(systemName:"plus.magnifyingglass").font(.title3).padding(9)
                }.buttonStyle(.plain).foregroundStyle(.gray).disabled(preview == nil).help("放大样例")
            }
        HStack(spacing:6) {
            Text("提示词").font(.headline)
            Text(explaining ? "· 示例仅在本机预览。发送时根据你的问题选择构图。" : "· " + style.summary).font(.callout).foregroundStyle(.secondary)
            Spacer()
            if dense {
                Menu("切换场景") {
                    ForEach(style.briefs) { brief in
                        Button { prompts[promptKey] = brief.content } label: {
                            if currentPrompt == brief.content { Label(brief.title,systemImage:"checkmark") }
                            else { Text(brief.title) }
                        }
                    }
                }.menuStyle(.borderlessButton).fixedSize().help("选择另一个提示词，预览仍为原始样例")
            }
            Button("恢复示例") { prompts[promptKey] = nil }.buttonStyle(.link).disabled(prompts[promptKey] == nil)
        }
        if dense {
            HStack(spacing:8) {
                TextField("输入你的主题，例如，多模态商品搜索",text:$subject).textFieldStyle(.roundedBorder)
                    .onSubmit { if !subject.isEmpty { prompts[promptKey] = style.prompt(for:subject) } }
                Button("套用主题") { prompts[promptKey] = style.prompt(for:subject) }
                    .disabled(subject.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                Button("改用选区或参考图") { prompts[promptKey] = style.prompt(for:"") }
                    .help("改写为参考素材提示词。返回聊天后，引用选区或附图再发送。")
            }
        }
        TextField("编辑提示词",text:Binding(get:{ currentPrompt },set:{ prompts[promptKey] = $0 }),
                  axis:.vertical)
            .textFieldStyle(.plain).font(.body).lineLimit(4...5).padding(10)
            .background(.background,in:RoundedRectangle(cornerRadius:9))
        HStack {
            Button("另存为 .excalidraw…") { preview?.save(name:sampleTitle) }
                .disabled(preview == nil)
            Button("复制提示词") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(currentPrompt,forType:.string)
            }
            Spacer()
            Button(explaining ? "使用技术讲解" : "只用风格") { use(template,palette,nil); dismiss() }
            Button("填入提示词") { use(template,palette,currentPrompt); dismiss() }
                .disabled(currentPrompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
        }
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
