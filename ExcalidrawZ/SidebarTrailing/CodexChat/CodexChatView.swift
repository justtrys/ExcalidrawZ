#if os(macOS) && CODEX_DESKTOP
import SwiftUI

struct CodexChatView: View {
    @ObservedObject var session: CodexChatSession
    @EnvironmentObject private var layout: LayoutState
    @EnvironmentObject private var files: FileState
    @EnvironmentObject private var locks: LockedContentStateStore
    @ObservedObject private var preferences = AIChatPreferences.shared
    @ObservedObject private var connection = CodexConnection.shared
    @State private var settings = false
    @State private var enlarged: PresentedImage?
    @State private var recipe: CodexTemplate?
    @State private var editingDirector: CodexChatSession.Message?
    @State private var comparingDirector: CodexChatSession.Message?
    @State private var confirmingClear = false
    @State private var showingHistory = false
    @State private var replacement: CodexChatSession.Message?
    @State private var focused = false
    private let accent = CodexStyle.auto.accent

    private struct PresentedImage: Identifiable {
        let id = UUID()
        let image: NSImage
        var draft: CodexCanvas.Preview?
    }

    private var canvas: CodexCanvas? {
        guard let file = files.currentActiveFile else { return nil }
        return CodexCanvas(fileState:files,fileID:file.id)
    }

    private var canAttach: Bool {
        preferences.effectiveAllowsFileAccess(for:files.currentActiveFile,lockState:locks.activeFileLockState)
    }

    var body: some View {
        VStack(spacing:0) {
            header
            Divider()
            if connection.backend != .builtin {
                chat
                    .toolbar { InspectorHeaderToolbar(title:"AI 聊天",isInspectorPresented:layout.isInspectorPresented) }
                    .task { connection.refresh() }
                    .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
                        connection.refresh()
                    }
            } else { AIChatView() }
        }
        .sheet(isPresented:$settings) { CodexSettings(session:session) }
        .sheet(isPresented:$showingHistory) {
            if let canvas, canAttach, session.historyStore != nil {
                CodexHistoryView(session:session,canvas:canvas,title:files.currentActiveFile?.name ?? "当前画稿") {
                    showingHistory = false
                    focused = true
                }
            }
        }
        .sheet(item:$recipe) { template in
            CodexGallerySheet(template:template,palette:connection.palette,canvas:canvas) { choice,palette,prompt in
                if !choice.isBlank { connection.palette = palette }
                session.choose(choice, fill:prompt)
                focused = true
            }
        }
        .sheet(item:$enlarged) { item in
            CodexPreviewSheet(image:item.image,save:item.draft.map { draft in { draft.save() } })
        }
        .sheet(item:$editingDirector) { item in
            if let canvas, let plan = item.reply?.director {
                CodexDirectorEditor(item:item,plan:plan,canvas:canvas,session:session)
            }
        }
        .sheet(item:$comparingDirector) { item in
            if let previous = session.directorParent(of:item) {
                CodexDirectorComparison(previous:previous,current:item)
            }
        }
        .confirmationDialog("开始新对话？",isPresented:$confirmingClear,titleVisibility:.visible) {
            Button("新建对话",role:session.losingTemporaryMessages || session.hasContent ? .destructive : nil) {
                session.newConversation()
                focused = true
            }
            Button("取消",role:.cancel) {}
        } message: {
            Text(session.losingTemporaryMessages || session.hasContent
                 ? "未保存的临时消息、附件和输入内容会清空。已保存的历史和画布内容会保留。"
                 : "本机保存的对话仍可从历史中打开。画布内容会保留。")
        }
        .confirmationDialog("替换引用的 \(replacement?.reference?.count ?? 0) 项？",isPresented:Binding(
            get:{ replacement != nil },set:{ if !$0 { replacement = nil } }),titleVisibility:.visible,
            presenting:replacement) { message in
                Button("替换所引用的选区",role:.destructive) {
                    if let canvas { session.apply(message,canvas:canvas,replace:true) }
                }
                Button("取消",role:.cancel) {}
            } message: { _ in
                Text("只替换本次消息引用的原图。手动改过或与外部相连的图形会保留。完成后可用 ⌘Z 撤销。")
            }
        .onChange(of:canAttach) { _, allowed in
            if !allowed {
                showingHistory = false
                enlarged = nil
                replacement = nil
                editingDirector = nil
                comparingDirector = nil
                session.removeReference()
                if session.messages.contains(where:{ $0.reference != nil }) { session.clear() }
            }
        }
        .onChange(of:files.currentActiveFile?.id) { _,_ in
            showingHistory = false
            enlarged = nil
            recipe = nil
            replacement = nil
            editingDirector = nil
            comparingDirector = nil
            focused = false
            confirmingClear = false
        }
    }

    private var header: some View {
        HStack(spacing:12) {
            if connection.backend != .builtin {
                Button {
                    session.choose(.director)
                    focused = true
                } label: {
                    Label("绘图导演",systemImage:CodexTemplate.director.symbol)
                        .font(.callout.weight(.semibold)).fixedSize()
                        .foregroundStyle(session.template == .director ? accent : .primary)
                }.help(CodexTemplate.director.summary)
                Button { recipe = session.template } label: {
                    Label("风格库",systemImage:"square.grid.2x2").font(.callout.weight(.medium)).fixedSize()
                }.help("查看空白模板、绘图风格和示例提示词")
                Button {
                    session.choose(.blank)
                    focused = true
                } label: {
                    Image(systemName:session.template == .blank ? "doc.fill" : "doc")
                        .foregroundStyle(session.template == .blank ? accent : .primary)
                }.help("空白模板 · 原文直发").accessibilityLabel("空白模板")
                Spacer(minLength:0)
                Button { confirmingClear = true } label: { Image(systemName:"square.and.pencil") }
                    .help("新对话").disabled(!session.canSwitchThread || (session.messages.isEmpty && !session.hasContent && session.historyIssue == nil))
            } else { Spacer() }
            Button { settings = true } label: { Image(systemName:"gearshape") }
                .help("聊天运行时与绘图偏好")
        }.buttonStyle(.plain).font(.system(size:15)).padding(.horizontal,15).padding(.vertical,11)
    }

    private var chat: some View {
        VStack(spacing:0) {
            if session.historyStore != nil && canAttach {
                CodexHistoryBar(session:session,connection:connection,show:{ showingHistory = true })
                Divider()
            }
            if session.messages.isEmpty && session.template == .director {
                CodexDirectorWelcome(canvas:canvas) {
                    if let canvas { session.tryDirector(on:canvas) }
                } fill: { prompt in
                    session.choose(.director,fill:prompt)
                    focused = true
                }
            } else if session.messages.isEmpty { CodexWelcome(template:session.template) { recipe = $0 } }
            else { conversation }
            if let error = connection.error {
                HStack {
                    Button { settings = true } label: {
                        Label("无法更新模型，检查运行时",systemImage:"exclamationmark.triangle")
                    }.buttonStyle(.plain).help(error)
                    Spacer()
                    Button("重试") { connection.refresh(force:true) }.buttonStyle(.link)
                }.font(.callout).foregroundStyle(.orange).padding(.horizontal,14).padding(.bottom,6)
            }
            if let last = session.messages.last, !session.template.isBlank, !session.busy, connection.selected != nil,
               !last.local, last.route != connection.runtime.conversationScope {
                Label("已切换服务，仅带上当前提供方的对话。",systemImage:"arrow.triangle.2.circlepath")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal,12)
            }
            if let issue = session.issue ?? connection.notice {
                HStack(alignment:.top) {
                    Text(issue).font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                        .fixedSize(horizontal:false,vertical:true)
                    Spacer()
                    Button {
                        if session.issue != nil { session.issue = nil } else { connection.notice = nil }
                    } label: { Image(systemName:"xmark") }.buttonStyle(.plain)
                }.padding(.horizontal,14).padding(.vertical,6)
            }
            CodexComposer(session:session,connection:connection,canvas:canvas,allowed:canAttach,focused:$focused,
                          gallery:{ recipe = $0 },enlarge:{ enlarged = PresentedImage(image:$0) })
        }
        .background(LinearGradient(colors:[accent.opacity(0.085),Color.clear,.pink.opacity(0.045)],
                                   startPoint:.topTrailing,endPoint:.bottomLeading))
        .tint(accent)
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:18) {
                    ForEach(session.messages) { item in message(item) }
                    if let progress = session.progress {
                        HStack(spacing:8) {
                            ProgressView().controlSize(.small)
                            Text(progress).foregroundStyle(.secondary)
                        }
                    }
                    Color.clear.frame(height:1).id("end")
                }.padding(14)
            }
            .onAppear { proxy.scrollTo("end",anchor:.bottom) }
            .onChange(of:session.transcriptID) { _,_ in proxy.scrollTo("end",anchor:.bottom) }
            .onChange(of:session.progress) { _,_ in
                withAnimation(.easeOut(duration:0.17)) { proxy.scrollTo("end",anchor:.bottom) }
            }
        }
    }

    private func message(_ item: CodexChatSession.Message) -> some View {
        VStack(alignment:.leading,spacing:10) {
            if !item.local {
                requestBubble(item)
            }
            if let error = item.issue {
                Text(error).foregroundStyle(.orange).textSelection(.enabled)
                Button("重新编辑") { session.restore(item); focused = true }.disabled(session.importing || session.capturing)
            }
            if let reply = item.reply { answer(item,reply:reply) }
        }.frame(maxWidth:.infinity,alignment:.leading)
        .task(id:session.transcriptID) {
            if let canvas, canAttach { await session.restorePreview(item,on:canvas) }
        }
    }

    private func requestBubble(_ item: CodexChatSession.Message) -> some View {
        VStack(alignment:.trailing,spacing:7) {
            if let ref = item.reference {
                Button { if let canvas { session.locate(ref.stamp,on:canvas) } } label: {
                    Label("引用 \(ref.count) 项" + (item.withSnapshot ? "与截图" : ""),systemImage:"scope")
                        .font(.caption)
                }.buttonStyle(.link).help("定位引用的原图")
            }
            if item.omittedAttachments {
                Label("原附件或选区未保存",systemImage:"paperclip").font(.caption).foregroundStyle(.secondary)
            }
            if !item.images.isEmpty {
                CodexImagesRow(images:item.images,enlarge:{ enlarged = PresentedImage(image:$0) })
            }
            if !item.prompt.isEmpty {
                Text(verbatim:item.prompt).textSelection(.enabled).lineSpacing(2)
            }
        }.padding(11).background(accent.opacity(0.115),in:RoundedRectangle(cornerRadius:14))
            .frame(maxWidth:.infinity,alignment:.trailing).padding(.leading,13)
    }

    @ViewBuilder
    private func answer(_ item: CodexChatSession.Message, reply: CodexDiagram) -> some View {
        HStack(spacing:6) {
            Label(item.model,systemImage:"sparkles").font(.callout.bold()).foregroundStyle(accent)
            if item.template == .director && item.revision > 0 {
                Text("第 \(item.revision) 版").font(.caption.weight(.medium)).fixedSize()
                    .padding(.horizontal,7).padding(.vertical,2).background(accent.opacity(0.09),in:Capsule())
            } else if item.template.isBlank || item.template == .explainer {
                Text(item.template.title).font(.caption).foregroundStyle(.secondary).fixedSize()
            }
        }
        if let chart = item.mermaid {
            if item.template == .explainer {
                Text("已在本机转换 Mermaid，保留原流程图布局。").font(.caption).foregroundStyle(.secondary)
            }
            if !chart.summary.isEmpty { Text(verbatim:chart.summary).textSelection(.enabled).lineSpacing(3) }
            DisclosureGroup("Mermaid 源码") {
                Text(verbatim:chart.source).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
            }.font(.caption).foregroundStyle(.secondary)
        } else if let plan = reply.director, item.preview != nil {
            CodexDirectorSummary(item:item,plan:plan)
        } else if !reply.message.isEmpty { Text(verbatim:reply.message).textSelection(.enabled).lineSpacing(3) }
        if item.template == .blank {
            HStack(spacing:12) {
                Button("复制回复") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(reply.message, forType:.string)
                }
                Button("用原文绘图…") {
                    session.restore(item, as:.drawing)
                    focused = true
                }
                .disabled(session.busy || session.importing || session.capturing ||
                          session.hasContent || session.waitingForSelection)
                .help("把原始消息及附件放回输入框并切换到空白绘图，确认后再发送")
            }.buttonStyle(.link).font(.callout)
        }
        if let preview = item.preview {
            draft(item,reply:reply,preview:preview)
        } else if (!reply.nodes.isEmpty || item.mermaid != nil) && !session.busy, let canvas {
            if item.restored {
                Button("恢复预览") { Task { await session.restorePreview(item,on:canvas) } }
            } else {
                Button("重新绘制预览") { session.redraw(item,as:item.template == .explainer ? .auto : reply.layout ?? .flow,on:canvas) }
            }
        }
    }

    @ViewBuilder
    private func draft(_ item: CodexChatSession.Message, reply: CodexDiagram, preview: CodexCanvas.Preview) -> some View {
        Button { enlarged = PresentedImage(image:preview.image,draft:preview) } label: {
            Image(nsImage:preview.image).resizable().scaledToFit().padding(11)
                .frame(maxWidth:.infinity,minHeight:94,maxHeight:220)
                .background(.white,in:RoundedRectangle(cornerRadius:12))
                .overlay(alignment:.topTrailing) {
                    Image(systemName:"arrow.up.left.and.arrow.down.right").font(.caption).foregroundStyle(.gray).padding(6)
                }
        }.buttonStyle(.plain).help("放大预览")
        if !preview.checks.isEmpty {
            DisclosureGroup("有 \(preview.checks.count) 项建议核对") {
                ForEach(preview.checks,id:\.self) { Text($0).fixedSize(horizontal:false,vertical:true) }
            }.font(.caption).foregroundStyle(.secondary)
        }
        if item.template == .director {
            directorActions(item,preview:preview)
        } else {
            draftTools(item,reply:reply,preview:preview)
        }
        placement(item)
    }

    private func directorActions(_ item: CodexChatSession.Message, preview: CodexCanvas.Preview) -> some View {
        let current = session.directorID == item.id && session.template == .director &&
            item.route == connection.runtime.conversationScope
        return HStack(spacing:10) {
            Button { editingDirector = item } label: {
                Label("调整",systemImage:"slider.horizontal.3")
            }.help("调整问题、结论、重点或固定节点")
            if session.directorParent(of:item) != nil {
                Button("对比") {
                    Task {
                        if let parent = session.directorParent(of:item), let canvas {
                            await session.restorePreview(parent,on:canvas)
                        }
                        if session.directorParent(of:item)?.preview != nil { comparingDirector = item }
                    }
                }.help("查看与上一版的差异")
            }
            if !current {
                Button("从此版继续") {
                    session.continueDrawing(item)
                    focused = true
                }
            }
            Spacer(minLength:0)
            Button { preview.save() } label: { Image(systemName:"square.and.arrow.down") }
                .help("另存为可编辑的 .excalidraw")
        }.font(.callout).buttonStyle(.plain).foregroundStyle(accent).disabled(session.busy)
    }

    private func draftTools(_ item: CodexChatSession.Message, reply: CodexDiagram, preview: CodexCanvas.Preview) -> some View {
        HStack(spacing:6) {
            if item.mermaid != nil {
                Label("可编辑流程图",systemImage:"square.on.square.dashed").foregroundStyle(.secondary)
            } else if let canvas {
                Menu {
                    if item.template == .explainer {
                        Text("本地换色，保留讲解图的构图与数据比例")
                    } else {
                        Text("仅在本机重新排版，不调用模型")
                        ForEach(CodexStyle.recipes) { style in
                            Button { session.redraw(item,as:style,on:canvas) } label: {
                                Label(style.title,systemImage:item.style == style ? "checkmark" : style.symbol)
                            }
                        }
                    }
                    Divider()
                    Menu("配色 · " + item.palette.title) {
                        ForEach(CodexPalette.allCases) { palette in
                            Button { session.redraw(item,as:item.style,palette:palette,on:canvas) } label: {
                                Label(palette.title,systemImage:item.palette == palette ? "checkmark" : palette.symbol)
                            }
                        }
                    }
                } label: {
                    if item.template == .explainer {
                        Label(CodexExplainer.title(reply.layout),systemImage:item.template.symbol)
                    } else { Label(item.style.title,systemImage:item.style.symbol) }
                }
                    .menuStyle(.borderlessButton).fixedSize().disabled(session.busy).help("在本机切换这张图的风格")
            }
            Spacer(minLength:0)
            if item.mermaid == nil {
                Text("\(reply.nodes.count) 节点 · \(reply.edges.count) 连线").lineLimit(1).foregroundStyle(.secondary)
            }
            if item.template == .explainer && item.mermaid == nil {
                Button {
                    if let json = try? JSONEncoder().encode(reply) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(String(decoding:json,as:UTF8.self),forType:.string)
                    }
                } label: { Image(systemName:"doc.on.doc") }
                .buttonStyle(.plain).help("复制图稿 JSON，可在 Skill 或本地预览中继续修改")
            }
            Button { preview.save() } label: { Image(systemName:"square.and.arrow.down") }
                .buttonStyle(.plain).help("另存为 .excalidraw 文件")
        }.font(.caption)
    }

    @ViewBuilder
    private func placement(_ item: CodexChatSession.Message) -> some View {
        let previous = session.directorInsertion(for:item)
        let standalone = item.template == .director ? previous == nil : session.lastInsert == nil
        if item.replacedBy != nil, let stamp = session.currentPlacement(of:item).locator {
            HStack {
                Label("画布已更新到第 \(session.currentPlacement(of:item).revision) 版",systemImage:"arrow.triangle.2.circlepath")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("定位") { if let canvas { session.locate(stamp,on:canvas) } }.buttonStyle(.link)
            }.font(.callout)
        } else if let stamp = item.locator {
            HStack {
                Label(item.savedPlacement != nil ? "曾插入此画稿" : item.resumed ? "已关联选区 · 将重新排版" : "已插入 · ⌘Z 可撤销",
                      systemImage:item.resumed ? "link" : "checkmark.circle").foregroundStyle(.secondary)
                Spacer()
                if item.savedPlacement != nil, let canvas {
                    Button("新增副本") { session.apply(item,canvas:canvas,replace:false) }
                        .buttonStyle(.link).disabled(session.busy)
                }
                Button("定位") { if let canvas { session.locate(stamp,on:canvas) } }.buttonStyle(.link)
            }.font(.callout)
        } else if let canvas {
            HStack {
                Button(standalone && item.reference == nil ? "插入画布" : "新增到画布") {
                    session.apply(item,canvas:canvas,replace:false)
                }.buttonStyle(.borderedProminent)
                if let previous {
                    Button("更新第 \(previous.revision) 版") { session.apply(item,canvas:canvas,replace:true) }
                        .help("只更新此图在画布上的版本，保留未变节点的标识。手动修改过的图不会被覆盖。")
                } else if let ref = item.reference {
                    Button("替换选区") { replacement = item }.disabled(!ref.canReplace || !canAttach)
                        .help(ref.canReplace ? "只替换消息中引用的原图" : "所选内容被锁定、成组或与外部图形相连")
                } else if item.template != .director && session.lastInsert != nil {
                    Button("替换上一版") { session.apply(item,canvas:canvas,replace:true) }
                        .help("仅替换上一次插入且未手动改动的图形")
                }
            }.disabled(session.busy)
            if previous == nil && item.reference?.canReplace == false {
                Text("选区包含受保护的图形或外部连接，可将新图插入旁边。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct CodexPreviewSheet: View {
    let image: NSImage
    let save: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var zoom = 1.0

    var body: some View {
        VStack(spacing:15) {
            GeometryReader { outer in
                let ratio = image.size.width / max(image.size.height,1)
                let width = min(outer.size.width - 32, (outer.size.height - 32) * ratio) * zoom
                ScrollView([.horizontal,.vertical]) {
                    Image(nsImage:image).resizable().scaledToFit()
                        .frame(width:max(1,width)).padding(16)
                        .frame(minWidth:outer.size.width,minHeight:outer.size.height)
                }
                .background(.white).clipShape(RoundedRectangle(cornerRadius:12))
            }
            HStack(spacing:12) {
                if let save { Button("另存为 .excalidraw…",action:save) }
                Spacer()
                Button("适应窗口") { zoom = 1 }
                Image(systemName:"minus.magnifyingglass")
                Slider(value:$zoom,in:1...5).frame(width:116).accessibilityLabel("预览缩放")
                Image(systemName:"plus.magnifyingglass")
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding().frame(width:760,height:510)
    }
}
#endif
