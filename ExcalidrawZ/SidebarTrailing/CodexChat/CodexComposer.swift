#if os(macOS) && CODEX_DESKTOP
import SwiftUI
import Combine
import UniformTypeIdentifiers

struct CodexImagesRow: View {
    let images: [CodexImage]
    let enlarge: (NSImage) -> Void
    var remove: ((UUID) -> Void)?

    var body: some View {
        HStack(spacing:6) {
            ForEach(images) { item in
                if let image = item.thumbnail {
                    Button { enlarge(image) } label: {
                        Image(nsImage:image).resizable().scaledToFit()
                            .frame(width:48,height:44).background(.white,in:RoundedRectangle(cornerRadius:7))
                            .clipShape(RoundedRectangle(cornerRadius:7))
                            .overlay(RoundedRectangle(cornerRadius:7).stroke(.secondary.opacity(0.2)))
                    }.buttonStyle(.plain).help(item.name)
                        .overlay(alignment:.topTrailing) {
                            if let remove {
                                Button { remove(item.id) } label: {
                                    Image(systemName:"xmark.circle.fill").symbolRenderingMode(.palette)
                                        .foregroundStyle(.white,Color.black.opacity(0.65))
                                }.buttonStyle(.plain).offset(x:3,y:-3).help("移除图片")
                            }
                        }
                }
            }
        }.padding(.top,3)
    }
}

struct CodexComposer: View {
    @ObservedObject var session: CodexChatSession
    @ObservedObject var connection: CodexConnection
    let canvas: CodexCanvas?
    let allowed: Bool
    @Binding var focused: Bool
    let gallery: (CodexStyle) -> Void
    let enlarge: (NSImage) -> Void
    @State private var inputHeight: CGFloat = 46
    @State private var targeted = false
    @State private var selected = [String]()
    @State private var preparing = false
    private var accent: Color { CodexStyle.auto.accent }
    private var incompatible: Bool { session.hasImages && connection.selected?.supportsImages == false }
    private var canSend: Bool {
        canvas != nil && !session.busy && !session.capturing && !session.importing &&
            !session.waitingForSelection && !preparing && session.hasContent && !incompatible &&
            (session.reference == nil || allowed) && (connection.backend != .works || connection.selected != nil)
    }

    var body: some View {
        VStack(spacing:7) {
            if session.waitingForSelection {
                HStack {
                    Image(systemName:"selection.pin.in.out")
                    Text("请在画布上拖动框选图形").lineLimit(2)
                    Spacer()
                    Button("取消") { session.waitingForSelection = false }.buttonStyle(.link)
                }.font(.callout).foregroundStyle(accent).padding(9)
                    .background(accent.opacity(0.08),in:RoundedRectangle(cornerRadius:10))
            }
            if incompatible {
                Text("此模型仅支持文字。请切换模型或移除图片。")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            }
            VStack(alignment:.leading,spacing:9) {
                if let ref = session.reference { referenceCard(ref) }
                if !session.images.isEmpty {
                    CodexImagesRow(images:session.images,enlarge:enlarge) { id in
                        session.images.removeAll { $0.id == id }
                    }
                    if session.input.isEmpty {
                        HStack(spacing:12) {
                            quick("照图重绘","按参考图重绘为可编辑图形，保留原文、层次与连接关系。")
                            quick("读图","解释图片中的主要内容和关键关系。只回答问题，暂时不要画图。")
                            quick("借用风格",session.reference == nil ?
                                "只借鉴参考图的布局、分组和配色，帮我画一张" :
                                "用参考图的布局和色彩风格重绘选区，完整保留选区的文字和关系。")
                        }.font(.caption)
                    }
                }
                if session.importing || session.capturing {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(session.importing ? "正在载入图片…" : "正在读取选区…").font(.callout)
                    }
                }
                ZStack(alignment:.topLeading) {
                    if session.input.isEmpty {
                        Text(session.hasImages ? "描述需求，或直接发送重绘…" :
                                session.reference == nil ? "描述想法，或粘贴参考图…" : "你想怎样修改选区？")
                            .font(.system(size:14)).foregroundStyle(.secondary).padding(.top,2)
                            .allowsHitTesting(false)
                    }
                    CodexPromptEditor(text:$session.input,focused:$focused,height:$inputHeight,
                                      addImages:session.add,submit:send).frame(height:inputHeight)
                }
                attachments
                Divider()
                HStack(spacing:8) {
                    CodexModelMenu(connection:connection,requiresVision:session.hasImages)
                        .layoutPriority(0)
                    Spacer(minLength:0)
                    CodexEffortMenu(connection:connection)
                    if session.busy {
                        Button { session.stop() } label: {
                            Image(systemName:"stop.circle.fill").font(.system(size:27)).foregroundStyle(accent)
                        }.buttonStyle(.plain).disabled(session.applying).help("停止")
                    } else {
                        Button(action:send) {
                            Image(systemName:"arrow.up.circle.fill").font(.system(size:27))
                                .foregroundStyle(canSend ? accent : Color.secondary.opacity(0.35))
                        }.keyboardShortcut(.return,modifiers:.command).buttonStyle(.plain)
                            .disabled(!canSend).help("发送 ⌘↩")
                    }
                }.font(.callout)
            }
            .padding(11)
            .background(.regularMaterial,in:RoundedRectangle(cornerRadius:17))
            .overlay(RoundedRectangle(cornerRadius:17).stroke(
                targeted ? accent : focused ? accent.opacity(0.54) : Color.secondary.opacity(0.19),
                lineWidth:targeted ? 2 : 1))
            .onDrop(of:[UTType.fileURL,UTType.image],isTargeted:$targeted) { providers in
                session.drop(providers)
                return true
            }
            HStack(spacing:4) {
                Text(footer).lineLimit(1).truncationMode(.tail).help(footer)
                Spacer(minLength:0)
                Text("⌘↩ 发送").fixedSize()
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal,5)
        }
        .padding(.horizontal,11).padding(.bottom,11).padding(.top,5)
        .task(id:canvas?.fileID) { await observeSelection() }
        .task(id:session.waitingForSelection ? selected : []) {
            guard let canvas, allowed, session.waitingForSelection, !selected.isEmpty else { return }
            // A marquee can emit dozens of intermediate selections. Freeze
            // only the final one after pointer-up, once the user requested it.
            do {
                try await Task.sleep(nanoseconds:180_000_000)
                while NSEvent.pressedMouseButtons != 0 { try await Task.sleep(nanoseconds:80_000_000) }
                try Task.checkCancellation()
                if session.waitingForSelection && allowed { session.capture(canvas) }
            } catch {}
        }
        .onChange(of:session.reference?.id) { _,id in if id != nil { focused = true } }
        .onDisappear { session.waitingForSelection = false }
    }

    private var footer: String {
        if targeted { return "松开以添加参考图片" }
        var parts = [String]()
        if !session.images.isEmpty { parts.append("\(session.images.count) 张图片") }
        if session.reference != nil { parts.append(session.withSnapshot ? "选区与截图" : "选区文字与布局") }
        if parts.isEmpty { return "仅发送对话给 " + connection.destination }
        return connection.destination + " · " + parts.joined(separator:" · ")
    }

    private var attachments: some View {
        HStack(spacing:7) {
            Button(action:chooseImages) {
                Image(systemName:"photo.badge.plus").font(.system(size:15))
                    .frame(width:22,height:23).contentShape(Rectangle())
            }.buttonStyle(.plain).help("添加图片，也可拖入或粘贴截图")
                .disabled(session.images.count >= CodexImage.limit || session.importing)
            Button(action:linkSelection) {
                HStack(spacing:4) {
                    Image(systemName:"selection.pin.in.out")
                    Text(session.waitingForSelection ? "取消" : session.reference != nil ? "更新" :
                            !allowed || selected.isEmpty ? "引用选区" : "引用 \(selected.count) 项")
                }.font(.callout).lineLimit(1).padding(.horizontal,7).frame(height:24)
                    .foregroundStyle(allowed && (!selected.isEmpty || session.waitingForSelection) ? accent : Color.secondary)
                    .background(allowed && !selected.isEmpty ? accent.opacity(0.105) : Color.secondary.opacity(0.08),
                                in:RoundedRectangle(cornerRadius:7))
            }.buttonStyle(.plain).disabled(!allowed || preparing || session.capturing)
                .help(allowed ? "引用当前框选的内容，也可以先点击再框选" : "文件受保护或已关闭 AI 访问")
            Spacer(minLength:0)
            Menu {
                ForEach(CodexStyle.allCases) { style in
                    Button { connection.style = style } label: {
                        Label(style.title,systemImage:connection.style == style ? "checkmark" : style.symbol)
                    }
                }
                Divider()
                Menu("配色 · " + connection.palette.title) {
                    ForEach(CodexPalette.allCases) { palette in
                        Button { connection.palette = palette } label: {
                            Label(palette.title,systemImage:connection.palette == palette ? "checkmark" : palette.symbol)
                        }
                    }
                }
                Button("浏览示例与提示词…") { gallery(connection.style == .auto ? .paper : connection.style) }
            } label: {
                HStack(spacing:4) {
                    Image(systemName:connection.style.symbol).foregroundStyle(connection.style.accent)
                    Text(connection.style.title).lineLimit(1)
                    Image(systemName:"chevron.down").font(.system(size:9,weight:.medium))
                }.font(.callout)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("绘图风格 · " + connection.style.summary)
        }
    }

    private func referenceCard(_ ref: CodexCanvas.Selection) -> some View {
        VStack(alignment:.leading,spacing:7) {
            HStack(spacing:7) {
                if let thumbnail = ref.thumbnail {
                    Button { enlarge(thumbnail) } label: {
                        Image(nsImage:thumbnail).resizable().scaledToFit().padding(2)
                            .frame(width:46,height:37).background(.white,in:RoundedRectangle(cornerRadius:6))
                    }.buttonStyle(.plain).help("预览引用的选区")
                }
                VStack(alignment:.leading,spacing:3) {
                    Text("已引用 \(ref.count) 项").font(.callout.weight(.semibold))
                    Text(!selected.isEmpty && Set(selected) != Set(ref.ids) ? "选区已变，点击更新" :
                         ref.summary.isEmpty ? "画布选区" : ref.summary)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength:0)
                Button { if let canvas { session.locate(ref.stamp,on:canvas) } } label: {
                    Image(systemName:"scope")
                }.help("定位到原选区")
                Button { session.removeReference() } label: { Image(systemName:"xmark.circle.fill") }
                    .help("取消引用")
            }.buttonStyle(.plain)
            HStack(spacing:10) {
                quick("解释","解释这个选区的主要内容和各部分的关系，暂时不用画图。")
                quick("美化","重新排版这个选区，保留文字和关系，统一颜色与间距，减少交叉连线。")
                quick("补充","保留选区中的内容，补充")
                Spacer(minLength:0)
                if ref.pixels != nil {
                    Toggle("附截图",isOn:$session.withSnapshot).toggleStyle(.checkbox).controlSize(.small)
                        .help("除了文字和布局，也把上方预览图发送给 " + connection.destination)
                }
            }.font(.caption)
        }.padding(8).background(accent.opacity(0.075),in:RoundedRectangle(cornerRadius:10))
    }

    private func quick(_ label:String,_ prompt:String) -> some View {
        Button(label) {
            if !session.input.isEmpty { session.input += "\n" }
            session.input += prompt
            focused = true
        }.buttonStyle(.link).fixedSize()
    }

    private func observeSelection() async {
        selected = []
        guard let canvas else { return }
        while !Task.isCancelled && canvas.fileState.excalidrawWebCoordinator == nil {
            try? await Task.sleep(nanoseconds:200_000_000)
        }
        guard let editor = canvas.fileState.excalidrawWebCoordinator else { return }
        for await ids in editor.$selectedElementIDs.removeDuplicates().values {
            guard !Task.isCancelled else { break }
            selected = ids
        }
    }

    private func linkSelection() {
        guard let canvas, allowed else { return }
        if session.waitingForSelection { session.waitingForSelection = false; return }
        preparing = true
        Task {
            defer { preparing = false }
            do {
                let active = try await canvas.prepareSelection()
                guard canvas.fileID == canvas.fileState.currentActiveFile?.id else { return }
                if active { session.capture(canvas) }
                else {
                    selected = []
                    focused = false
                    session.waitingForSelection = true
                }
            } catch { session.issue = error.localizedDescription }
        }
    }

    private func chooseImages() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "每条消息可添加 4 张图片，每张不超过 25 MB。"
        if panel.runModal() == .OK {
            session.add(panel.urls.map(CodexImage.Source.file))
            focused = true
        }
    }

    private func send() {
        guard canSend, let canvas else { return }
        session.send(runtime:connection.runtime,canvas:canvas,style:connection.style,
                     palette:connection.palette,direction:connection.direction,model:connection.selected)
    }
}
#endif
