#if os(macOS) && CODEX_DESKTOP
import SwiftUI
import UniformTypeIdentifiers

struct CodexChatView: View {
    @ObservedObject var session: CodexChatSession
    @EnvironmentObject private var layout: LayoutState
    @EnvironmentObject private var files: FileState
    @EnvironmentObject private var locks: LockedContentStateStore
    @ObservedObject private var preferences = AIChatPreferences.shared
    @AppStorage("CodexChat.selected") private var useCodex = true
    @AppStorage("CodexChat.executable") private var executable = ""
    @AppStorage("CodexChat.model") private var model = ""
    @AppStorage("CodexChat.effort") private var effort = ""
    @State private var settings = false
    @State private var enlarged: CodexChatSession.Message?
    @State private var confirmingClear = false
    @FocusState private var focused: Bool
    private let accent = Color(red:0.35,green:0.30,blue:0.85)

    private var runtime: Binding<CodexRuntime> {
        Binding(get: { CodexRuntime(executable:executable,model:model,effort:effort) },
                set: { executable = $0.executable; model = $0.model; effort = $0.effort })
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
            HStack(spacing:10) {
                Picker("AI 运行时",selection:$useCodex) {
                    Text("Codex").tag(true)
                    Text("内置 AI").tag(false)
                }.labelsHidden().pickerStyle(.segmented).disabled(session.busy)
                if useCodex {
                    Button { confirmingClear = true } label: {
                        Image(systemName:"square.and.pencil")
                    }.help("新对话").disabled(session.applying || (session.messages.isEmpty && session.input.isEmpty))
                    Button { settings = true } label: {
                        Image(systemName:"gearshape")
                    }.help("配置 Codex")
                }
            }.buttonStyle(.plain).padding(.horizontal,14).padding(.vertical,10)
            Divider()
            if useCodex {
                chat
                    .toolbar {
                        InspectorHeaderToolbar(title:"AI 聊天",isInspectorPresented:layout.isInspectorPresented)
                    }
            } else {
                AIChatView()
            }
        }
        .sheet(isPresented:$settings) { CodexSettings(runtime:runtime) }
        .sheet(item:$enlarged) { item in
            if let preview = item.preview {
                CodexPreviewSheet(image:preview.image) { save(preview) }
            }
        }
        .confirmationDialog("开始新对话？",isPresented:$confirmingClear,titleVisibility:.visible) {
            Button("清空对话",role:.destructive) { session.clear(); focused = true }
            Button("取消",role:.cancel) {}
        } message: { Text("已插入画布的图形会保留。") }
        .onChange(of:canAttach) { _, allowed in if !allowed { session.attachSelection = false } }
        .onChange(of:files.currentActiveFile?.id) { _,_ in enlarged = nil }
    }

    private var chat: some View {
        VStack(spacing:0) {
            if session.messages.isEmpty {
                welcome
            } else {
                conversation
            }
            if let issue = session.issue {
                HStack(alignment:.top) {
                    Text(issue).font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                    Spacer()
                    Button { session.issue = nil } label: { Image(systemName:"xmark") }.buttonStyle(.plain)
                }.padding(.horizontal,14).padding(.vertical,6)
            }
            composer
        }
        .background {
            LinearGradient(colors:[accent.opacity(0.095),Color.clear,.pink.opacity(0.045)],
                           startPoint:.topTrailing,endPoint:.bottomLeading)
        }
        .tint(accent)
    }

    private var welcome: some View {
        ScrollView {
            VStack(spacing:14) {
                Image(systemName:"sparkles")
                    .font(.system(size:29,weight:.medium)).foregroundStyle(LinearGradient(
                        colors:[accent,.pink], startPoint:.topLeading,endPoint:.bottomTrailing))
                    .frame(width:64,height:64)
                    .background(.regularMaterial,in:Circle())
                    .shadow(color:accent.opacity(0.19),radius:16,y:5)
                    .padding(.top,37)
                Text("用 Codex 画图").font(.title2.bold())
                Text("描述想法，预览后插入画布。\n每个图形和标签都可以继续编辑。")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(3)
                    .padding(.bottom,12)
                example("arrow.triangle.branch","画业务流程","画一个订单流程，从下单、支付到发货，包含支付失败的分支。",.blue)
                example("server.rack","设计系统架构","画一个应用架构图，包含客户端、网关、服务、缓存和数据库。",.purple)
                example("point.3.connected.trianglepath.dotted","梳理思路","用思维导图梳理一个新产品从调研到上线的关键工作。",.teal)
            }.padding(.horizontal,16).padding(.bottom,18)
        }
    }

    private func example(_ symbol:String,_ title:String,_ prompt:String,_ color:Color) -> some View {
        Button {
            session.input = prompt
            focused = true
        } label: {
            HStack(spacing:10) {
                Image(systemName:symbol).foregroundStyle(color)
                    .frame(width:30,height:30).background(color.opacity(0.11),in:Circle())
                Text(title).fontWeight(.medium)
                Spacer()
                Image(systemName:"arrow.up.left").foregroundStyle(.tertiary)
            }
            .padding(.horizontal,12).padding(.vertical,10)
            .background(.regularMaterial,in:RoundedRectangle(cornerRadius:15))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:18) {
                    ForEach(session.messages) { item in
                        message(item)
                    }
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
            .onChange(of:session.progress) { _,_ in
                withAnimation(.easeOut(duration:0.17)) { proxy.scrollTo("end",anchor:.bottom) }
            }
        }
    }

    private func message(_ item:CodexChatSession.Message) -> some View {
        VStack(alignment:.leading,spacing:10) {
            VStack(alignment:.trailing,spacing:5) {
                if item.attached { Label("附加选区",systemImage:"selection.pin.in.out").font(.caption).foregroundStyle(.secondary) }
                Text(verbatim:item.prompt).textSelection(.enabled)
            }.padding(11).background(accent.opacity(0.12),in:RoundedRectangle(cornerRadius:14))
                .frame(maxWidth:.infinity,alignment:.trailing).padding(.leading,18)
            if let error = item.issue {
                Text(error).foregroundStyle(.orange).textSelection(.enabled)
                Button("重新编辑") { session.input = item.prompt; focused = true }
            }
            if let reply = item.reply {
                Label("Codex",systemImage:"sparkles").font(.callout.bold()).foregroundStyle(accent)
                if !reply.message.isEmpty { Text(verbatim:reply.message).textSelection(.enabled).lineSpacing(3) }
                if let preview = item.preview {
                    Button { enlarged = item } label: {
                        Image(nsImage:preview.image).resizable().scaledToFit().padding(9)
                            .frame(maxWidth:.infinity,minHeight:90,maxHeight:220)
                            .background(.white,in:RoundedRectangle(cornerRadius:12))
                            .overlay(alignment:.topTrailing) {
                                Image(systemName:"arrow.up.left.and.arrow.down.right").foregroundStyle(.gray).padding(7)
                            }
                    }.buttonStyle(.plain).help("放大预览")
                    HStack {
                        Text("\(reply.nodes.count) 个节点 · \(reply.edges.count) 条连线").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button { save(preview) } label: {
                            Label("另存为",systemImage:"square.and.arrow.down")
                        }.buttonStyle(.link).font(.caption).help("单独保存为 .excalidraw 文件")
                    }
                    if item.applied {
                        Label("已插入 · ⌘Z 可撤销",systemImage:"checkmark.circle").foregroundStyle(.secondary).font(.callout)
                    } else if let canvas {
                        HStack {
                            Button(session.lastInsert == nil ? "插入画布" : "新增到画布") {
                                session.apply(item,canvas:canvas,replace:false)
                            }.buttonStyle(.borderedProminent)
                            if session.lastInsert != nil {
                                Button("替换上一版") { session.apply(item,canvas:canvas,replace:true) }
                                    .help("仅替换本次对话上一次插入且未手动改动的图形")
                            }
                        }.disabled(session.busy)
                    }
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private var composer: some View {
        VStack(spacing:9) {
            VStack(alignment:.leading,spacing:12) {
                TextField("描述图形，或继续提问…",text:$session.input,axis:.vertical)
                    .textFieldStyle(.plain).lineLimit(2...7).focused($focused)
                    .onSubmit { send() }
                HStack(spacing:8) {
                    Button { settings = true } label: {
                        HStack(spacing:4) {
                            Image(systemName:"terminal")
                            Text(model.isEmpty ? "Codex" : model).lineLimit(1).truncationMode(.middle)
                            Image(systemName:"chevron.down").font(.caption2)
                        }
                    }.buttonStyle(.plain).foregroundStyle(.secondary).help("配置 Codex 运行时")
                    Spacer(minLength:0)
                    Toggle(isOn:$session.attachSelection) {
                        Label("选区",systemImage:"selection.pin.in.out")
                    }
                    .toggleStyle(.button).controlSize(.small)
                    .help(canAttach ? "发送时附加选中元素的文字、颜色、布局和连接关系" : "文件受保护或已关闭 AI 访问")
                    .disabled(!canAttach || session.busy)
                    if session.busy {
                        Button { session.stop() } label: {
                            Image(systemName:"stop.circle.fill").font(.system(size:27)).foregroundStyle(accent)
                        }.buttonStyle(.plain).disabled(session.applying).help("停止")
                    } else {
                        Button { send() } label: {
                            Image(systemName:"arrow.up.circle.fill").font(.system(size:27))
                                .foregroundStyle(canSend ? accent : Color.secondary.opacity(0.4))
                        }.keyboardShortcut(.return,modifiers:.command).buttonStyle(.plain)
                            .disabled(!canSend).help("发送 ⌘↩")
                    }
                }
            }
            .padding(12)
            .background(.regularMaterial,in:RoundedRectangle(cornerRadius:18))
            .overlay(RoundedRectangle(cornerRadius:18).stroke(focused ? accent.opacity(0.4) : Color.secondary.opacity(0.17)))
            Text(session.attachSelection ? "本次发送会包含选区文字和布局" : "仅发送对话给 Codex · ⌘↩ 发送")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(12)
    }

    private var canSend: Bool {
        canvas != nil && !session.busy && !session.input.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
    }

    private func send() {
        if canSend, let canvas { session.send(runtime:runtime.wrappedValue,canvas:canvas) }
    }

    private func save(_ preview: CodexCanvas.Preview) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Codex.excalidraw"
        if let type = UTType(filenameExtension:"excalidraw") {
            panel.allowedContentTypes = [type]
        }
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        do {
            try preview.drawingData().write(to:destination,options:.atomic)
        } catch {
            NSAlert(error:error).runModal()
        }
    }
}

private struct CodexPreviewSheet: View {
    let image: NSImage
    let save: () -> Void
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
                Button("另存为 .excalidraw…",action:save)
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
