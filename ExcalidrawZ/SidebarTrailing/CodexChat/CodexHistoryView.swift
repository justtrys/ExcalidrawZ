#if os(macOS) && CODEX_DESKTOP
import SwiftUI

struct CodexHistoryBar: View {
    @ObservedObject var session: CodexChatSession
    @ObservedObject var connection: CodexConnection
    let show: () -> Void
    @State private var confirming = false
    private var saving: Bool { session.historyState.saving }

    private var mayIncludeContext: Bool {
        guard !session.template.isBlank, session.template != .director else { return false }
        let route = connection.runtime.conversationScope
        return session.messages.lazy.filter {
            !$0.local && $0.route == route && $0.reply != nil && !$0.template.isBlank && $0.template != .director
        }.suffix(6).contains { $0.restored }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:6) {
                Button(action:show) {
                    Label("对话历史",systemImage:"clock.arrow.circlepath")
                    if session.historyState.count > 0 {
                        Text("\(session.historyState.count)").monospacedDigit().foregroundStyle(.secondary)
                    }
                }.buttonStyle(.plain).disabled(!session.canSwitchThread)
                    .help("查看当前画稿的本机历史和图稿版本")
                Spacer(minLength:2)
                Toggle(saving ? "本机保存" : "临时会话",isOn:Binding(get:{ saving },set:{ enabled in
                    if session.messages.isEmpty { setSaving(enabled) }
                    else { confirming = true }
                }))
                    .toggleStyle(.switch).controlSize(.mini).fixedSize()
                    .disabled(!session.canSwitchThread)
                    .accessibilityLabel("在本机保存对话")
                    .accessibilityValue(saving ? "已开启" : "临时会话")
                    .help(saving ? "默认在本机保存。关闭后这份画稿使用临时会话，已有历史保留。"
                                 : "当前画稿使用临时会话。重新开启只保存之后的对话。")
            }.font(.callout)
            if let problem = session.historyIssue {
                Text(problem).font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            } else if mayIncludeContext {
                let enabled = session.contextRoute == connection.runtime.conversationScope
                Button {
                    session.toggleContext(for:connection.runtime)
                } label: {
                    Label(enabled ? "下次发送带入前文" : "下次发送带入前文（可选）",
                          systemImage:enabled ? "checkmark.square.fill" : "square")
                }.buttonStyle(.plain).font(.caption).foregroundStyle(enabled ? Color.accentColor : Color.secondary)
                    .disabled(session.busy)
                    .help("仅本次发送，最多包含同一服务最近 6 轮普通对话。不包括空白模板、空白绘图和导演版本。")
            }
        }.padding(.horizontal,14).padding(.vertical,8)
        .alert(saving ? "切换到临时会话？" : "恢复本机保存？",isPresented:$confirming) {
            Button("取消",role:.cancel) {}
            Button(saving ? "开始临时会话" : "保存后续对话") { setSaving(!saving) }
        } message: {
            Text((saving
                ? "这份画稿会保持临时会话，直到你重新开启本机保存。已有历史保留，其他画稿不受影响。"
                : "将为这份画稿新建对话，之后的文字和图稿版本会保存在本机。临时消息不会补存。")
                + (session.losingTemporaryMessages ? "\n当前未保存的消息和预览将清空。" : ""))
        }
    }

    private func setSaving(_ enabled: Bool) {
        do { try session.setHistorySaving(enabled) }
        catch { session.issue = error.localizedDescription }
    }
}

/// Browsing happens in a separate value snapshot. Dismissing the sheet leaves
/// the active prompt, selected revision, canvas and last-opened thread untouched.
@MainActor
final class CodexHistoryBrowser: ObservableObject {
    typealias Summary = CodexHistoryStore.Summary
    typealias Message = CodexChatSession.Message
    @Published var threads = [Summary]()
    @Published var current: Summary?
    @Published var turns = [Message]()
    @Published private(set) var selected: Message?
    @Published private(set) var previewToken = UUID()
    @Published var error: String?
    @Published var previewError: String?
    @Published var query = ""

    func refresh(_ session: CodexChatSession, prefer id: UUID? = nil) {
        do {
            threads = try session.historyStore?.summaries(matching:query) ?? []
            let target = id ?? current?.id ?? session.historyThread?.id
            select(threads.first { $0.id == target } ?? threads.first,in:session)
        } catch { self.error = error.localizedDescription }
    }

    func select(_ thread: Summary?, in session: CodexChatSession) {
        error = nil
        current = thread
        turns = []
        pick(nil)
        guard let thread else { return }
        do {
            let (_,messages) = try session.readHistory(thread.id)
            turns = messages
            let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
            let match = term.isEmpty ? nil : messages.last { item in
                item.prompt.localizedStandardContains(term) || CodexHistoryTurn(item).searchText.localizedStandardContains(term)
            }
            pick(match ?? messages.last)
        } catch { self.error = error.localizedDescription }
    }

    func pick(_ item: Message?) {
        selected = item
        previewError = nil
        // A search or rename may reload the same message ID without its image.
        previewToken = UUID()
    }

    func render(on canvas: CodexCanvas) async {
        let token = previewToken
        guard let item = selected, item.canRender, item.preview == nil else { return }
        do {
            let preview = try await CodexChatSession.makePreview(item,on:canvas)
            guard !Task.isCancelled, token == previewToken else { return }
            selected?.preview = preview
        } catch {
            if !Task.isCancelled && token == previewToken { previewError = error.localizedDescription }
        }
    }
}

struct CodexHistoryView: View {
    @ObservedObject var session: CodexChatSession
    let canvas: CodexCanvas
    let title: String
    @StateObject var browser = CodexHistoryBrowser()
    let close: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var confirmation: Action?
    @State private var pendingThread: CodexHistoryStore.Summary?
    @State private var pendingVersion: UUID?
    @Environment(\.colorScheme) private var scheme
    @State private var enlarged = false
    private let accent = CodexStyle.auto.accent
    private var ink: Color { scheme == .dark ? Color(red:0.74,green:0.72,blue:1) : accent }
    private enum Action: String, Identifiable {
        case open = "打开这段对话？"
        case resume = "从这一版继续？"
        case remove = "删除这段对话？"
        case removeAll = "清空当前画稿的全部对话？"
        var id: String { rawValue }
        var deletes: Bool { self == .remove || self == .removeAll }
    }

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                Label("对话历史",systemImage:"clock.arrow.circlepath").font(.title3.weight(.semibold))
                Text(title).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(.horizontal,20).padding(.vertical,16)
            Divider()
            HStack(spacing:0) {
                sidebar.frame(width:236).background(.quaternary.opacity(0.45))
                Divider()
                VStack(alignment:.leading,spacing:0) {
                    if let thread = browser.current { threadHeader(thread) }
                    if let error = browser.error {
                        Label(error,systemImage:"exclamationmark.triangle").foregroundStyle(.orange).padding()
                    }
                    if let item = browser.selected {
                        detail(item)
                    } else {
                        ContentUnavailableView(browser.query.isEmpty ? "还没有保存的对话" : "没有匹配的对话",
                                               systemImage:"bubble.left.and.bubble.right",
                                               description:Text(emptyDescription))
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.frame(width:746,height:578).tint(ink)
        .background(scheme == .dark ? Color(white:0.15) : Color(nsColor:.windowBackgroundColor))
        .sheet(isPresented:$enlarged) {
            if let preview = browser.selected?.preview {
                CodexPreviewSheet(image:preview.image,save:{ preview.save() })
            }
        }
        .task(id:browser.query) {
            if !browser.query.isEmpty { try? await Task.sleep(for:.milliseconds(160)) }
            if !Task.isCancelled { browser.refresh(session) }
        }
        .task(id:browser.previewToken) { await browser.render(on:canvas) }
        .alert("重命名对话",isPresented:$renaming) {
            TextField("对话名称",text:$newTitle)
            Button("取消",role:.cancel) {}
            Button("保存") { rename() }
        }
        .alert(item:$confirmation) { action in
            let message = action.deletes ? "删除后无法恢复。已插入画布的图形和未发送的输入会保留。" : "当前临时消息、预览和未发送的输入会清空。已保存的对话会保留。"
            return Alert(title:Text(action.rawValue),message:Text(message),
                         primaryButton:.destructive(Text(action.deletes ? "删除" : "继续")) { perform(action) },
                         secondaryButton:.cancel(Text("取消")))
        }
    }

    private var emptyDescription: String {
        if !browser.query.isEmpty { return "试试标题、提示词或图中的文字。" }
        return session.historyState.saving
            ? "本机保存已开启。发送第一条消息后，对话和图稿版本就会出现在这里。"
            : "当前是临时会话。回到聊天栏开启本机保存，可保存之后的对话。"
    }

    private var sidebar: some View {
        VStack(alignment:.leading,spacing:10) {
            TextField("搜索对话和图稿",text:$browser.query)
                .textFieldStyle(.roundedBorder).padding(.horizontal,12).padding(.top,14)
            ScrollView {
                LazyVStack(spacing:5) {
                    ForEach(browser.threads) { entry in
                        let selected = browser.current?.id == entry.id
                        Button {
                            browser.select(entry,in:session)
                        } label: {
                            VStack(alignment:.leading,spacing:6) {
                                Text(verbatim:entry.title).font(.body.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                                HStack(spacing:5) {
                                    Text(entry.updated,format:.dateTime.month().day().hour().minute())
                                    Spacer()
                                    Text("\(entry.count) 条")
                                }.font(.caption).foregroundStyle(.secondary)
                            }.padding(10).frame(maxWidth:.infinity,alignment:.leading)
                                .background(selected ? ink.opacity(0.14) : Color.clear,in:RoundedRectangle(cornerRadius:9))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal,9)
            }
            Divider()
            HStack {
                Label(session.historyState.saving ? "仅存本机" : "临时会话",systemImage:"internaldrive")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("清空历史") { confirmation = .removeAll }
                    .buttonStyle(.plain).disabled(session.historyState.count == 0)
            }.font(.callout).padding(.horizontal,14).padding(.bottom,13)
        }
    }

    private func threadHeader(_ entry: CodexHistoryStore.Summary) -> some View {
        HStack(spacing:14) {
            Text(verbatim:entry.title).font(.headline).lineLimit(1)
            Spacer()
            Button { pendingThread = entry; newTitle = entry.title; renaming = true } label: { Image(systemName:"pencil") }.help("重命名对话")
            Button { request(.remove) } label: { Image(systemName:"trash") }.help("删除对话")
        }.buttonStyle(.plain).padding(.horizontal,20).padding(.top,17)
    }

    private func versionLabel(for item: CodexChatSession.Message, index: Int) -> String {
        guard item.revision > 0 else { return "第 \(index+1) 条" }
        let boards = browser.turns.filter { $0.revision == 1 }.map(\.directorBoard)
        let number = "第 \(item.revision) 版"
        guard boards.count > 1, let board = boards.firstIndex(of:item.directorBoard) else { return number }
        return "图 \(board+1) · " + number
    }

    private var versions: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:8) {
                    ForEach(Array(browser.turns.enumerated()),id:\.element.id) { index,item in
                        let selected = browser.selected?.id == item.id
                        Button {
                            browser.pick(item)
                        } label: {
                            Text(versionLabel(for:item,index:index))
                                .font(.callout.weight(.medium)).foregroundStyle(selected ? Color.white : Color.primary)
                                .padding(.horizontal,11).padding(.vertical,6)
                                .background(selected ? accent : Color.secondary.opacity(0.10),in:Capsule())
                        }.buttonStyle(.plain).id(item.id)
                            .help(item.prompt.isEmpty ? item.reply?.title ?? item.model : item.prompt)
                    }
                }
            }
            .onChange(of:browser.selected?.id,initial:true) { _,id in
                if let id { proxy.scrollTo(id,anchor:.center) }
            }
        }
    }

    private func detail(_ item: CodexChatSession.Message) -> some View {
        VStack(alignment:.leading,spacing:0) {
            versions.padding(.horizontal,20).padding(.vertical,12)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    if !item.prompt.isEmpty {
                        Text(verbatim:item.prompt).lineSpacing(2).textSelection(.enabled)
                            .padding(11).background(accent.opacity(0.10),in:RoundedRectangle(cornerRadius:12))
                            .frame(maxWidth:.infinity,alignment:.trailing)
                    }
                    if item.omittedAttachments {
                        Label("原附件或选区未保存",systemImage:"paperclip").font(.caption).foregroundStyle(.secondary)
                    }
                    Label(item.template.title + " · " + item.model,systemImage:item.template.symbol)
                        .font(.callout.weight(.medium)).foregroundStyle(ink).lineLimit(1)
                    let text = item.mermaid?.summary ?? item.reply?.message ?? item.issue ?? ""
                    if !text.isEmpty { Text(verbatim:text).textSelection(.enabled).lineSpacing(2) }
                    if let preview = item.preview {
                        Button { enlarged = true } label: {
                            Image(nsImage:preview.image).resizable().scaledToFit().padding(9)
                                .frame(maxWidth:.infinity,maxHeight:201).background(.white,in:RoundedRectangle(cornerRadius:12))
                                .overlay(RoundedRectangle(cornerRadius:12).stroke(.secondary.opacity(0.15)))
                                .overlay(alignment:.topTrailing) {
                                    Image(systemName:"arrow.up.left.and.arrow.down.right")
                                        .font(.caption).foregroundStyle(.gray).padding(7)
                                }
                        }.buttonStyle(.plain).help("放大预览").accessibilityLabel(item.reply?.title ?? "图稿预览")
                    } else if let problem = browser.previewError {
                        Text(problem).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
                    } else if item.canRender {
                        ProgressView("正在本机恢复预览…").controlSize(.small).frame(maxWidth:.infinity,minHeight:100)
                    }
                    if !item.changes.isEmpty {
                        DisclosureGroup("这一版的调整") {
                            Text(item.changes.joined(separator:" · ")).frame(maxWidth:.infinity,alignment:.leading)
                        }.font(.callout).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,20).padding(.vertical,12)
            }.id(item.id)
            Divider()
            HStack(spacing:9) {
                Text("回看不会修改画布").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("打开对话") { request(.open) }
                if item.reply?.director != nil && item.revision > 0 {
                    Button("从第 \(item.revision) 版继续") { request(.resume) }
                        .buttonStyle(.borderedProminent).tint(accent).disabled(item.preview == nil)
                        .help("下一次发送时，导演会以所选图稿为基础。")
                }
            }.padding(.horizontal,20).padding(.vertical,14)
        }
    }

    private func request(_ action: Action) {
        pendingThread = browser.current
        pendingVersion = browser.selected?.id
        if action.deletes || session.losingTemporaryMessages || session.hasContent { confirmation = action }
        else { perform(action) }
    }

    private func rename() {
        guard let entry = pendingThread else { return }
        do {
            try session.historyStore?.rename(entry,to:newTitle)
            browser.query = ""
            browser.refresh(session,prefer:entry.id)
        } catch { browser.error = error.localizedDescription }
    }

    private func perform(_ action: Action) {
        do {
            switch action {
            case .remove, .removeAll:
                if action == .remove && pendingThread == nil { return }
                try session.deleteHistory(action == .remove ? pendingThread : nil)
                browser.refresh(session)
            case .open, .resume:
                guard let entry = pendingThread, entry.id == browser.current?.id,
                      action == .open || pendingVersion == browser.selected?.id else { return }
                try session.openHistory(entry.id,continuing:action == .resume ? browser.selected : nil)
                close()
            }
        } catch { browser.error = error.localizedDescription }
    }
}
#endif
