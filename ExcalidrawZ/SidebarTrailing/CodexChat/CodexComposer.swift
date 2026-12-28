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
    let gallery: (CodexTemplate) -> Void
    let enlarge: (NSImage) -> Void
    @State private var inputHeight: CGFloat = 46
    @State private var targeted = false
    @State private var inspecting = false
    @State private var selected = [String]()
    @State private var preparing = false
    private var accent: Color { CodexStyle.auto.accent }
    private var incompatible: Bool { session.hasImages && connection.selected?.supportsImages == false }
    private var canSend: Bool {
        canvas != nil && !session.busy && !session.capturing && !session.importing &&
            !session.waitingForSelection && !preparing && session.hasContent && !incompatible &&
            (session.reference == nil || allowed) && (session.canPreviewPlan || connection.backend != .works || connection.selected != nil)
    }

    var body: some View {
        VStack(spacing:7) {
            if session.template == .director { directorControls }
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
                        Text(placeholder)
                            .font(.system(size:14)).foregroundStyle(.secondary).padding(.top,2)
                            .allowsHitTesting(false)
                    }
                    CodexPromptEditor(text:$session.input,focused:$focused,height:$inputHeight,
                                      addImages:session.add,submit:send).frame(height:inputHeight)
                }
                if let canvas, session.canPreviewPlan {
                    Button { session.previewPlan(on:canvas,palette:connection.palette) } label: {
                        Label("本地预览讲解图",systemImage:"eye")
                    }.buttonStyle(.link).disabled(session.busy || session.importing || session.capturing)
                        .help("直接解析图稿，不发送给模型。")
                }
                if let canvas, session.pastedChart != nil {
                    Button { session.previewLocally(on:canvas) } label: {
                        Label("本地预览 Mermaid",systemImage:"eye")
                    }.buttonStyle(.link).disabled(session.busy || session.importing || session.capturing)
                        .help("直接生成可编辑预览，不发送给模型")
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
                            Image(systemName:session.canPreviewPlan ? "eye.circle.fill" : "arrow.up.circle.fill").font(.system(size:27))
                                .foregroundStyle(canSend ? accent : Color.secondary.opacity(0.35))
                        }.keyboardShortcut(.return,modifiers:.command).buttonStyle(.plain)
                            .disabled(!canSend).help(session.canPreviewPlan ? "本地预览 ⌘↩" : "发送 ⌘↩")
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
                if session.template == .blank {
                    Button { inspecting = true } label: {
                        Label(footer, systemImage:"eye").lineLimit(1).truncationMode(.tail)
                    }.buttonStyle(.plain).help("查看本次发送给 " + connection.destination + " 的原文和附件")
                        .disabled(session.reference != nil && !allowed)
                } else {
                    Text(footer).lineLimit(1).truncationMode(.tail).help(footer)
                }
                Spacer(minLength:0)
                Text(session.canPreviewPlan ? "⌘↩ 预览" : "⌘↩ 发送").fixedSize()
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal,5)
        }
        .padding(.horizontal,11).padding(.bottom,11).padding(.top,5)
        .sheet(isPresented:$inspecting) {
            if session.template == .blank && (session.reference == nil || allowed) {
                CodexOriginalSheet(session:session, destination:connection.destination)
            }
        }
        .onChange(of:allowed) { _, value in if !value { inspecting = false } }
        .onChange(of:session.template) { _,_ in inspecting = false }
        .onChange(of:canvas?.fileID) { _,_ in inspecting = false }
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

    @ViewBuilder
    private var directorControls: some View {
        let base = session.directorBase(for:connection.runtime)
        let question = session.directorQuestion(for:connection.runtime)
        if base != nil || question != nil {
            VStack(alignment:.leading,spacing:7) {
                HStack(spacing:5) {
                    Image(systemName:question == nil ? "arrow.triangle.branch" : "questionmark.circle")
                        .foregroundStyle(accent)
                    if question != nil {
                        Text("补充上一个问题").fontWeight(.medium)
                    } else if let base {
                        Text("继续第 \(base.revision) 版").fontWeight(.medium).fixedSize()
                        if !base.pinned.isEmpty {
                            Label("\(base.pinned.count)",systemImage:"pin.fill").help("已固定的节点数量")
                        }
                        Text(base.reply?.title ?? "").lineLimit(1).foregroundStyle(.secondary)
                    }
                    Spacer(minLength:0)
                    Button("另起新图") { session.startDrawing(); focused = true }
                        .buttonStyle(.link).fixedSize().help("保留已有版本，下次发送不附带之前的图")
                }
                if let base, session.input.isEmpty, !session.busy, question == nil, !session.hasContent {
                    HStack(spacing:8) {
                        revisionButton("精简",base,"保留结论和必要条件，精简重复文字，让读者一眼看清主线。")
                        revisionButton("展开重点",base,"围绕「" + (base.reply?.director?.emphasis ?? "") + "」展开关键步骤，保留其他节点和连线。资料不足先问我。")
                        revisionButton("检查逻辑",base,"检查结论与各条连线的依据，澄清条件和方向，优化容易误读的地方，不要补造事实。")
                    }
                }
            }.font(.caption).padding(.horizontal,5).disabled(session.busy)
        }
    }

    private func revisionButton(_ label: String,_ base: CodexChatSession.Message,_ prompt: String) -> some View {
        Button {
            session.continueDrawing(base,suggestion:prompt)
            focused = true
        } label: {
            Text(label).padding(.horizontal,8).padding(.vertical,4)
                .background(accent.opacity(0.08),in:Capsule())
        }.buttonStyle(.plain).help("填入修改要求，编辑后再发送")
    }

    private var placeholder: String {
        switch session.template {
        case .director:
            if session.directorQuestion(for:connection.runtime) != nil { return "补充关键信息，接着画…" }
            return session.directorBase(for:connection.runtime) == nil ? "我想让大家看懂…" : "这张图还想怎么改？"
        case .blank: return "写下你的原文，不附加提示词…"
        case .drawing: return "描述想画的内容，不限定风格…"
        case .explainer: return "想讲清什么问题？可粘贴材料或图稿 JSON…"
        case .styled:
            if session.hasImages { return "描述需求，或直接发送重绘…" }
            return session.reference == nil ? "描述想法，或粘贴参考图…" : "你想怎样修改选区？"
        }
    }

    private var footer: String {
        if targeted { return "松开以添加参考图片" }
        if session.canPreviewPlan { return "已识别图稿 · 仅在本机处理" }
        var parts = [String]()
        if !session.images.isEmpty { parts.append("\(session.images.count) 张图片") }
        if session.reference != nil { parts.append(session.withSnapshot ? "选区与截图" : "选区文字与布局") }
        if session.template.isBlank {
            let mode = session.template == .blank ? "原文直发" : "仅附绘图格式"
            return mode + " · " + (parts.isEmpty ? "不带历史" : parts.joined(separator:" · "))
        }
        if session.template == .director {
            if let base = session.directorBase(for:connection.runtime) { parts.insert("第 \(base.revision) 版图稿",at:0) }
            if session.directorQuestion(for:connection.runtime) != nil { parts.append("待补充的问题") }
            return connection.destination + " · " + (parts.isEmpty ? "不带历史" : parts.joined(separator:" · "))
        }
        if parts.isEmpty { return "发送对话给 " + connection.destination }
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
                templateButton(.director, label:"AI 绘图导演 · 围绕目标持续修改")
                Divider()
                templateButton(.blank, label:"空白模板 · 原文直发")
                templateButton(.drawing, label:"空白绘图 · 仅绘图格式")
                templateButton(.explainer, label:"技术讲解 · 按问题构图")
                Divider()
                ForEach(CodexStyle.allCases) { style in
                    templateButton(.styled(style), label:style.title)
                }
                Divider()
                Menu("配色 · " + connection.palette.title) {
                    ForEach(CodexPalette.allCases) { palette in
                        Button { connection.palette = palette } label: {
                            Label(palette.title,systemImage:connection.palette == palette ? "checkmark" : palette.symbol)
                        }
                    }
                }
                Button("浏览模板与提示词…") { gallery(session.template) }
            } label: {
                HStack(spacing:4) {
                    Image(systemName:session.template.symbol).foregroundStyle(session.template.style.accent)
                    Text(session.template == .director ? "绘图导演" : session.template.title).lineLimit(1)
                    Image(systemName:"chevron.down").font(.system(size:9,weight:.medium))
                }.font(.callout)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(session.template.summary).accessibilityLabel("提示词模板，" + session.template.title)
        }
    }

    private func templateButton(_ choice: CodexTemplate, label: String) -> some View {
        Button {
            session.choose(choice)
            focused = true
        } label: {
            Label(label,systemImage:session.template == choice ? "checkmark" : choice.symbol)
        }.help(choice.summary)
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
            if ref.director != nil, let canvas {
                Button {
                    session.resumeDrawing(on:canvas)
                    focused = true
                } label: {
                    Label("继续这张导演图",systemImage:"movieclapper")
                }.buttonStyle(.link).disabled(!allowed || session.busy || session.importing || session.capturing)
                    .help("本地读取图中的文字和连线。后续修改会重新排版，点击更新前不会改变原图。")
            }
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
        session.send(runtime:connection.runtime,canvas:canvas,
                     palette:connection.palette,direction:connection.direction,model:connection.selected)
    }
}

struct CodexOriginalSheet: View {
    @ObservedObject var session: CodexChatSession
    let destination: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let original = CodexTemplate.original(session.input, selection: session.reference?.context)
        VStack(alignment:.leading, spacing:14) {
            Label("发送前预览",systemImage:"eye").font(.title2.bold())
            Text("交给 " + destination + " 的文字如下。应用不会加入模板、历史对话、偏好或绘图指令。")
                .foregroundStyle(.secondary).fixedSize(horizontal:false, vertical:true)
            ScrollView {
                if original.isEmpty {
                    Text("没有附加文字").foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
                } else {
                    Text(verbatim:original).font(.system(.body,design:.monospaced)).textSelection(.enabled)
                        .frame(maxWidth:.infinity,alignment:.leading)
                }
            }.frame(height:230).padding(12).background(.background,in:RoundedRectangle(cornerRadius:10))
            if session.reference != nil {
                Label("已附加你引用的选区数据，移除引用即可取消。",systemImage:"selection.pin.in.out")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if session.hasImages {
                HStack(spacing:8) {
                    ForEach(session.images) { image in
                        if let thumbnail = image.thumbnail {
                            Image(nsImage:thumbnail).resizable().scaledToFit().frame(width:60,height:44)
                        }
                    }
                    if session.withSnapshot, let thumbnail = session.reference?.thumbnail {
                        Image(nsImage:thumbnail).resizable().scaledToFit().frame(width:60,height:44)
                    }
                    Text("图片单独发送").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Button("复制文字") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(original,forType:.string)
                }.disabled(original.isEmpty)
                Spacer()
                Button("返回编辑") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width:535)
    }
}
#endif
