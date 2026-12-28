#if os(macOS) && CODEX_DESKTOP
import SwiftUI
import AppKit

/// The inspector can be closed while work is running. Everything that belongs
/// to one document stays here, never in shared runtime preferences.
@MainActor
final class CodexChatSession: ObservableObject {
    struct Message: Identifiable {
        var id = UUID()
        let prompt: String
        let model: String
        let route: String
        let images: [CodexImage]
        let reference: CodexCanvas.Selection?
        let withSnapshot: Bool
        let template: CodexTemplate
        var style: CodexStyle
        var palette: CodexPalette
        var reply: CodexDiagram?
        var mermaid: CodexMermaid?
        var local = false
        var preview: CodexCanvas.Preview?
        var inserted: String?
        var placedRoles = [String:String]()
        var replacedBy: UUID?
        var directorParent: UUID?
        var resumed = false
        var directorBoard = UUID()
        var revision = 0
        var pinned = Set<String>()
        var changes = [String]()
        var issue: String?
        var restored = false
        var omittedAttachments = false
        var savedPlacement: CodexHistoryTurn.Placement?
        var locator: String? { inserted ?? savedPlacement?.locator }
        var canRender: Bool { mermaid != nil || reply?.nodes.isEmpty == false }
    }

    // Each window keeps the choice shown in its composer. Other windows
    // can change the default for future chats, never a pending raw draft.
    private let connection: CodexConnection
    @Published private(set) var template: CodexTemplate {
        didSet { connection.template = template }
    }

    init(connection: CodexConnection? = nil) {
        let selected = connection ?? CodexConnection.shared
        self.connection = selected
        self.template = selected.template
    }

    // Only an unchanged insertion can be undone automatically. Once the
    // author edits the draft, the entire text belongs to them.
    private var beforeExample: String?
    @Published var input = "" {
        didSet { if oldValue != input { beforeExample = nil } }
    }

    func choose(_ choice: CodexTemplate, fill: String? = nil) {
        let insert = fill?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        if choice.isBlank || choice == .director { contextRoute = nil }
        if choice.isBlank || choice == .director || insert, let beforeExample { input = beforeExample }
        template = choice
        guard insert, let fill else { return }
        let original = input
        input = original.isEmpty ? fill : original + "\n" + fill
        if !template.isBlank { beforeExample = original }
    }

    @Published var images = [CodexImage]()
    @Published var reference: CodexCanvas.Selection?
    @Published var withSnapshot = false
    @Published var waitingForSelection = false
    @Published private(set) var capturing = false
    @Published private(set) var importing = false
    @Published private(set) var messages = [Message]()
    @Published private(set) var progress: String?
    @Published private(set) var applying = false
    @Published private(set) var lastInsert: String?
    @Published private(set) var directorID: UUID?
    @Published private(set) var directorQuestionID: UUID?
    @Published var issue: String?
    @Published private(set) var historyStore: CodexHistoryStore?
    @Published private(set) var historyState = CodexHistoryStore.State()
    @Published private(set) var historyThread: CodexHistoryStore.Summary?
    @Published private(set) var historyIssue: String?
    @Published private(set) var contextRoute: String?
    @Published private(set) var transcriptID = UUID()
    private var historyKey: String?
    private var historyBlocked = false
    private var permissionCheck: (() -> Bool)?
    private var work: Task<Void,Never>?
    private var requestID = UUID()
    private var importTask: Task<Void,Never>?
    private var captureTask: Task<Void,Never>?
    private var documentToken = UUID()

    var busy: Bool { progress != nil }
    var hasImages: Bool { !images.isEmpty || (reference?.pixels != nil && withSnapshot) }
    var hasContent: Bool { !input.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || !images.isEmpty || reference != nil }

    func clear() {
        historyStore = nil
        permissionCheck = nil
        historyKey = nil
        historyState = .init()
        resetTranscript()
    }

    private func resetTranscript(keepingDraft: Bool = false) {
        transcriptID = UUID()
        contextRoute = nil
        historyThread = nil
        historyIssue = nil
        historyBlocked = false
        documentToken = UUID()
        stop(persist:false)
        importTask?.cancel()
        importing = false
        if !keepingDraft {
            images = []
            removeReference()
            beforeExample = nil
            input = ""
        }
        messages.removeAll()
        issue = nil
        lastInsert = nil
        directorID = nil
        directorQuestionID = nil
    }

    func stop(persist: Bool = true) {
        let wasBusy = busy
        requestID = UUID()
        work?.cancel()
        work = nil
        if progress != nil, let last = messages.last, last.reply == nil, last.issue == nil {
            messages[messages.count-1].issue = "已停止生成"
        }
        progress = nil
        applying = false
        if wasBusy && persist { saveHistory() }
    }

    func removeReference() {
        captureTask?.cancel()
        captureTask = nil
        waitingForSelection = false
        capturing = false
        reference = nil
        withSnapshot = false
    }

    func capture(_ canvas: CodexCanvas) {
        guard !capturing else { return }
        issue = nil
        waitingForSelection = false
        capturing = true
        let token = documentToken
        captureTask = Task {
            defer { if token == documentToken && !Task.isCancelled { capturing = false; captureTask = nil } }
            do {
                let selected = try await canvas.captureSelection()
                try Task.checkCancellation()
                guard token == documentToken else { return }
                reference = selected
                withSnapshot = selected.includesImage
            } catch {
                if token == documentToken && !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }

    func locate(_ stamp: String, on canvas: CodexCanvas) {
        let token = documentToken
        Task {
            do { try await canvas.reveal(stamp) }
            catch { if token == documentToken { issue = error.localizedDescription } }
        }
    }

    func add(_ images: [CodexImage.Source]) { load(images,providers:[]) }
    func drop(_ providers: [NSItemProvider]) { load([],providers:providers) }

    private func load(_ sources: [CodexImage.Source],providers: [NSItemProvider]) {
        guard !importing else { issue = "请等当前图片载入后再添加。"; return }
        guard sources.count + providers.count + images.count <= CodexImage.limit else {
            issue = "每条消息最多附加 \(CodexImage.limit) 张图片。"
            return
        }
        importing = true
        issue = nil
        let token = documentToken
        importTask = Task {
            defer { if token == documentToken { importing = false; importTask = nil } }
            var queue = sources
            for provider in providers {
                do { queue.append(try await CodexImage.source(from:provider)) }
                catch { if token == documentToken { issue = error.localizedDescription } }
                guard token == documentToken else { return }
            }
            for source in queue {
                do {
                    let image = try await source.load()
                    guard token == documentToken else { return }
                    images.append(image)
                } catch {
                    if token == documentToken { issue = error.localizedDescription }
                }
            }
        }
    }

    func restore(_ message: Message, as choice: CodexTemplate? = nil) {
        guard !importing && !capturing else { return }
        beforeExample = nil
        template = choice ?? message.template
        if template == .director {
            directorID = message.restored ? nil : message.directorParent
            directorQuestionID = nil
        }
        input = message.prompt
        images = message.images
        reference = message.reference
        withSnapshot = message.withSnapshot
        waitingForSelection = false
        issue = nil
    }

    static func history(_ messages: [Message], for runtime: CodexRuntime, includingRestored: Bool = false) -> [CodexRuntime.Turn] {
        let route = runtime.conversationScope
        // A raw turn stays private to that send, even after switching back
        // to a style that normally includes previous turns.
        return messages.filter {
            (includingRestored || !$0.restored) && !$0.local && $0.route == route && !$0.template.isBlank && $0.template != .director
        }.compactMap { item in
            item.reply.map { CodexRuntime.Turn(prompt:item.prompt,reply:$0) }
        }
    }

    var canPreviewPlan: Bool {
        guard template == .explainer, images.isEmpty, reference == nil, !waitingForSelection,
              input.utf8.count <= 128_000 else { return false }
        return input.drop(while:{ $0.isWhitespace }).first == "{" &&
            input.contains("\"nodes\"") && input.contains("\"edges\"")
    }

    func previewPlan(on canvas: CodexCanvas, palette: CodexPalette) {
        guard canPreviewPlan, !busy, !importing, !capturing else { return }
        do {
            let plan = try CodexDiagram.decode(Data(input.utf8))
            guard !plan.nodes.isEmpty else { throw CodexIssue.problem("本地图稿中没有可编辑的节点。") }
            let item = Message(prompt:input,model:"本地预览",route:"",images:[],reference:nil,
                               withSnapshot:false,template:.explainer,style:.auto,palette:palette,
                               reply:plan,local:true)
            input = ""
            messages.append(item)
            redraw(item,as:.auto,on:canvas)
        } catch { issue = error.localizedDescription }
    }

    var pastedChart: CodexMermaid? {
        guard template == .drawing, images.isEmpty, reference == nil, !waitingForSelection else { return nil }
        return CodexMermaid(input)
    }

    func previewLocally(on canvas: CodexCanvas) {
        guard !busy, !importing, !capturing, let chart = pastedChart else { return }
        let item = Message(prompt:input,model:"本地预览",route:"",images:[],reference:nil,withSnapshot:false,
                           template:.drawing,style:.auto,palette:.studio,
                           reply:CodexDiagram(message:input,nodes:[],edges:[]),mermaid:chart,local:true)
        input = ""
        messages.append(item)
        redraw(item,as:.auto,on:canvas)
    }

    func send(runtime: CodexRuntime, canvas: CodexCanvas, palette: CodexPalette = .studio, direction: String = "", model: CodexModel? = nil) {
        guard !busy, !importing, !capturing, hasContent else { return }
        // A complete pasted plan is local even when submitted from the keyboard.
        if canPreviewPlan { previewPlan(on:canvas,palette:palette); return }
        if runtime.backend == .works, model == nil || model?.model != runtime.model {
            issue = "请先在滴普 Works 列表中选择可用模型。"
            return
        }
        if hasImages && model?.supportsImages == false {
            issue = "当前模型仅支持文字，请切换到支持图片的模型或移除附件。"
            return
        }
        let template = self.template
        let prompt = template.prompt(input, hasAttachments: !images.isEmpty)
        let style = template.style
        guard prompt.count <= 8000 else { issue = "请将消息缩短至 8,000 字以内。"; return }
        let route = runtime.conversationScope
        let name = model?.displayName ?? (runtime.model.isEmpty ? runtime.backend.title : runtime.model)
        let attribution = [model?.providerName,name].compactMap { $0 }.joined(separator:" · ")
        let base = template == .director ? directorBase(for:runtime) : nil
        let context = template == .director ? directorContext(for:runtime) : .init()
        let chosenPalette = base?.palette ?? palette
        var item = Message(prompt:prompt,model:attribution,route:route,
                           images:images,reference:reference,withSnapshot:withSnapshot,template:template,style:style,palette:chosenPalette)
        if let base {
            item.directorParent = base.id
            item.directorBoard = base.directorBoard
            item.pinned = base.pinned
        }
        let history = template.isBlank || template == .director ? [] :
            Self.history(messages,for:runtime,includingRestored:contextRoute == route)
        contextRoute = nil
        issue = nil
        input = ""
        images = []
        removeReference()
        messages.append(item)
        saveHistory()
        let index = messages.count-1
        let token = UUID()
        requestID = token
        progress = template == .director ? (base == nil ? "正在提炼主线与重点…" : "正在调整第 \(base?.revision ?? 1) 版…")
            : runtime.backend.title + (hasVisuals(item) ? " 正在读图…" : " 正在思考…")
        work = Task {
            defer { if requestID == token { progress = nil; work = nil; saveHistory() } }
            do {
                var pixels = item.images.map(\.png)
                if let pinned = item.reference {
                    guard pinned.fileID == canvas.fileID else { throw CodexIssue.problem("请重新引用当前画布的选区。") }
                    try await canvas.ensureReadable()
                    if item.withSnapshot, let png = pinned.pixels { pixels.append(png) }
                }
                try Task.checkCancellation()
                let response = try await runtime.generate(prompt:prompt,history:history,selection:item.reference?.context,
                                                          images:pixels,selectionHasImage:item.withSnapshot && item.reference?.pixels != nil,
                                                          template:template,direction:direction,directing:context)
                try Task.checkCancellation()
                guard canvas.fileState.currentActiveFile?.id == canvas.fileID, token == requestID else { return }
                messages[index].reply = response
                if response.nodes.isEmpty {
                    if template == .director {
                        directorQuestionID = item.id
                        return
                    }
                    guard template == .drawing || template == .explainer else { return }
                    if let chart = CodexMermaid(response.message) {
                        messages[index].mermaid = chart
                    } else if template == .explainer {
                        // Technical questions and missing data can produce a text answer.
                        return
                    } else {
                        throw CodexIssue.problem("回复中没有可编辑的图形。请重新编辑，要求返回完整的节点和连线。")
                    }
                }
                try await render(index,style:style,palette:chosenPalette,on:canvas,token:token)
            } catch {
                if token == requestID { messages[index].issue = error.localizedDescription }
            }
        }
    }

    private func hasVisuals(_ message: Message) -> Bool {
        !message.images.isEmpty || (message.withSnapshot && message.reference?.pixels != nil)
    }

    /// Initial generation, local imports and retries share the same preview path.
    /// A fresh preview cannot mutate the previously inserted version.
    private func render(_ i:Int, style:CodexStyle, palette:CodexPalette, on canvas:CodexCanvas, token:UUID) async throws {
        guard requestID == token, let graph = messages[i].reply else { return }
        if messages[i].mermaid != nil { progress = "正在转换 Mermaid…" }
        else if messages[i].template == .director { progress = "正在安排空间、检查重点与连线…" }
        else if messages[i].template == .explainer { progress = "正在检查图稿并排版…" }
        else { progress = "正在绘制预览…" }
        let preview = try await Self.makePreview(messages[i],on:canvas,style:style,palette:palette)
        try Task.checkCancellation()
        guard requestID == token else { return }
        messages[i].preview = preview
        if let plan = graph.director, messages[i].revision == 0 {
            let board = messages[i].directorBoard
            let next = (messages.filter { $0.directorBoard == board }.map(\.revision).max() ?? 0) + 1
            let prior = directorParent(of:messages[i])
            messages[i].revision = next
            if let before = prior?.reply?.director {
                var changes = CodexDirector.changes(from:before,to:plan)
                if palette != prior?.palette { changes.append("更换配色") }
                messages[i].changes = changes
            }
            directorID = messages[i].id
            directorQuestionID = nil
        }
        messages[i].style = messages[i].template == .explainer || graph.director != nil ? .auto : (style == .auto ? graph.layout ?? .flow : style)
        messages[i].palette = palette
        messages[i].inserted = nil
        messages[i].savedPlacement = nil
        messages[i].placedRoles = [:]
        messages[i].issue = nil
    }

    func redraw(_ message: Message, as style: CodexStyle, palette: CodexPalette? = nil, on canvas: CodexCanvas) {
        guard !busy, message.template != .director || message.preview == nil,
              let graph = message.reply, !graph.nodes.isEmpty || message.mermaid != nil,
              let i = messages.firstIndex(where:{ $0.id == message.id }) else { return }
        if message.preview == nil && message.local { saveHistory() }
        let token = UUID()
        requestID = token
        progress = "正在绘制预览…"
        issue = nil
        work = Task {
            defer { if requestID == token { progress = nil; work = nil; saveHistory() } }
            do {
                try Task.checkCancellation()
                try await render(i,style:style,palette:palette ?? message.palette,on:canvas,token:token)
            } catch {
                if requestID == token {
                    if message.preview == nil { messages[i].issue = error.localizedDescription }
                    else { issue = error.localizedDescription }
                }
            }
        }
    }

    func apply(_ message: Message, canvas: CodexCanvas, replace: Bool) {
        guard !busy, let current = messages.first(where:{ $0.id == message.id }),
              (current.locator == nil || (current.restored && !replace)), let preview = current.preview else { return }
        let ancestor = replace ? directorInsertion(for:current) : nil
        let prior = replace ? (ancestor?.inserted ?? current.reference?.stamp ??
            (current.template == .director ? nil : lastInsert)) : nil
        let reuse = preview.identities(reusing:ancestor?.placedRoles ?? [:])
        if replace {
            guard prior != nil || ancestor?.savedPlacement != nil, ancestor != nil || current.reference?.canReplace != false else {
                issue = "选区包含锁定元素或与其他图形关联，请选择新增。"
                return
            }
        }
        issue = nil
        applying = true
        progress = replace ? (ancestor != nil || current.reference == nil ? "正在更新画布上的图…" : "正在替换引用的选区…") : "正在插入画布…"
        let token = UUID()
        requestID = token
        work = Task {
            defer { if requestID == token { applying = false; progress = nil; work = nil; saveHistory() } }
            do {
                if replace && (current.reference != nil || ancestor?.reference != nil) { try await canvas.ensureReadable() }
                var checked = prior
                if let saved = ancestor?.savedPlacement { checked = try await canvas.verifiedStamp(saved) }
                try Task.checkCancellation()
                let stamp = try await canvas.apply(preview,replacing:checked,reuse:reuse)
                guard requestID == token, let i = messages.firstIndex(where: { $0.id == current.id }) else { return }
                if current.template != .director { lastInsert = stamp }
                messages[i].inserted = stamp
                messages[i].savedPlacement = nil
                messages[i].replacedBy = nil
                messages[i].placedRoles = preview.roles.mapValues { reuse[$0] ?? $0 }
                if let ancestor, let previous = messages.firstIndex(where:{ $0.id == ancestor.id }) {
                    messages[previous].replacedBy = current.id
                }
            } catch {
                if requestID == token { issue = error.localizedDescription }
            }
        }
    }
}

// A conversation may contain several independent drawings. Follow explicit
// parents, not sidebar order, even after an unrelated insert or a failed turn.
extension CodexChatSession {
    func directorParent(of item: Message) -> Message? {
        guard let id = item.directorParent else { return nil }
        return messages.first { $0.id == id && $0.directorBoard == item.directorBoard && $0.reply?.director != nil }
    }

    /// Revising an older preview may branch the story. If its canvas copy
    /// has since been updated, use the most recent verified stamp of that
    /// copy. A separately inserted copy never joins this chain.
    func currentPlacement(of item: Message) -> Message {
        var latest = messages.first { $0.id == item.id } ?? item
        var visited = Set<UUID>()
        while let id = latest.replacedBy, visited.insert(id).inserted,
              let next = messages.first(where:{ $0.id == id && $0.locator != nil && $0.directorBoard == item.directorBoard }) {
            latest = next
        }
        return latest
    }

    func directorInsertion(for item: Message) -> Message? {
        guard item.template == .director else { return nil }
        var ancestor = directorParent(of:item)
        var visited = Set<UUID>()
        while let parent = ancestor, visited.insert(parent.id).inserted {
            if parent.locator != nil { return currentPlacement(of:parent) }
            ancestor = directorParent(of:parent)
        }
        return nil
    }

    func directorBase(for runtime: CodexRuntime) -> Message? {
        guard let directorID else { return nil }
        return messages.first { $0.id == directorID && $0.route == runtime.conversationScope &&
            $0.preview != nil && $0.reply?.director != nil }
    }

    func directorQuestion(for runtime: CodexRuntime) -> Message? {
        guard let directorQuestionID else { return nil }
        return messages.first { $0.id == directorQuestionID && $0.route == runtime.conversationScope &&
            $0.directorParent == directorBase(for:runtime)?.id }
    }

    func directorContext(for runtime: CodexRuntime) -> CodexDirector.Context {
        let base = directorBase(for:runtime)
        var context = CodexDirector.Context(base:base?.reply,pinned:base?.pinned ?? [],
                                             notes:base?.preview?.checks ?? [])
        if let question = directorQuestion(for:runtime), let text = question.reply?.message {
            context.clarification = [question.prompt,text]
        }
        return context
    }

    /// Reconnect directly from an explicit selection, even without saved history.
    func resumeDrawing(on canvas: CodexCanvas) {
        guard !busy, !capturing, !importing, let selected = reference,
              selected.fileID == canvas.fileID, let source = selected.director, selected.canReplace else { return }
        let token = UUID()
        let scope = connection.runtime.conversationScope
        requestID = token
        issue = nil
        progress = "正在本地恢复选中的图…"
        work = Task {
            defer { if requestID == token { progress = nil; work = nil; saveHistory() } }
            do {
                try await canvas.ensureReadable()
                let preview = try await canvas.explainerPreview(source.graph,palette:source.palette)
                try await canvas.ensureReadable()
                try Task.checkCancellation()
                guard requestID == token, reference?.id == selected.id else { return }
                var item = Message(prompt:"",model:"从选区恢复",route:scope,images:[],reference:selected,
                                   withSnapshot:false,template:.director,style:.auto,palette:source.palette,
                                   reply:source.graph,local:true,preview:preview,inserted:selected.stamp,
                                   placedRoles:source.roles,resumed:true,revision:1)
                item.changes = ["按选区现有文字和连线重新排版。"]
                choose(.director)
                removeReference()
                messages.append(item)
                directorID = item.id
                directorQuestionID = nil
            } catch {
                if token == requestID { issue = error.localizedDescription }
            }
        }
    }

    func tryDirector(on canvas: CodexCanvas) {
        guard !busy, !importing, !capturing else { return }
        do {
            let graph = try CodexDirector.compose(CodexDirector.example)
            let example = Message(prompt:"",model:"本地示例",route:connection.runtime.conversationScope,
                                  images:[],reference:nil,withSnapshot:false,template:.director,style:.auto,
                                  palette:connection.palette,reply:graph,local:true)
            startDrawing()
            messages.append(example)
            redraw(example,as:.auto,on:canvas)
        } catch { issue = error.localizedDescription }
    }

    func startDrawing() {
        guard !busy else { return }
        directorID = nil
        directorQuestionID = nil
        issue = nil
        choose(.director)
    }

    func continueDrawing(_ message: Message, suggestion: String = "") {
        guard !busy, let item = messages.first(where:{ $0.id == message.id }),
              item.preview != nil, item.reply?.director != nil else { return }
        guard item.route == connection.runtime.conversationScope else {
            issue = "请切回这张图使用的服务，再从此版继续。"
            return
        }
        choose(.director)
        directorID = item.id
        directorQuestionID = nil
        issue = nil
        if !suggestion.isEmpty { input += (input.isEmpty ? "" : "\n") + suggestion }
    }

    /// Editing the conclusion, emphasis or palette makes a new local preview.
    /// Content locks are session constraints and do not require a redraw.
    func refine(_ message: Message, title: String, subtitle: String, focus: String,
                palette: CodexPalette, pinned: Set<String>, canvas: CodexCanvas) {
        guard !busy, let index = messages.firstIndex(where:{ $0.id == message.id }),
              let previous = messages[index].reply, var plan = previous.director, message.preview != nil,
              pinned.isSubset(of:Set(plan.items.map(\.id))) else { return }
        plan.title = title.trimmingCharacters(in:.whitespacesAndNewlines)
        plan.subtitle = subtitle.trimmingCharacters(in:.whitespacesAndNewlines)
        plan.focus = focus
        if plan == previous.director && palette == message.palette {
            messages[index].pinned = pinned
            saveHistory()
            continueDrawing(messages[index])
            return
        }
        do {
            let graph = try CodexDirector.compose(plan,context:.init(base:previous,pinned:pinned))
            var edit = Message(prompt:"",model:"本地调整",route:message.route,images:[],reference:nil,
                               withSnapshot:false,template:.director,style:.auto,palette:palette,reply:graph,local:true)
            edit.directorParent = message.id
            edit.directorBoard = message.directorBoard
            edit.pinned = pinned
            choose(.director)
            messages.append(edit)
            redraw(edit,as:.auto,on:canvas)
        } catch { issue = error.localizedDescription }
    }
}

// MARK: - Drawing-scoped history

extension CodexChatSession {
    var canSwitchThread: Bool { !busy && !importing && !capturing }
    var losingTemporaryMessages: Bool {
        !messages.isEmpty && (historyIssue != nil || (!historyState.saving && messages.contains { !$0.restored }))
    }

    /// Called only after the inspector has checked the access and lock state.
    func attachHistory(to files: FileState, locks: LockedContentStateStore) async {
        guard let file = files.currentActiveFile, !file.isInTrash,
              AIChatPreferences.shared.effectiveAllowsFileAccess(for:file,lockState:locks.activeFileLockState),
              let key = CodexHistoryStore.key(for:file.aiConversationFileScope) else {
            if historyStore != nil { clear() }
            return
        }
        guard key != historyKey else { return }
        let fileID = file.id
        let token = documentToken
        guard await LockedContentAIGuard.canAIRead(activeFile:file),
              !Task.isCancelled, documentToken == token else { return }
        let permitted = { [weak files, weak locks] in
            guard let active = files?.currentActiveFile, let locks, active.id == fileID, !active.isInTrash else { return false }
            return AIChatPreferences.shared.effectiveAllowsFileAccess(for:active,lockState:locks.activeFileLockState)
        }
        guard permitted(), key != historyKey else { return }
        let store = CodexHistoryStore(document:key)
        permissionCheck = permitted
        historyStore = store
        historyKey = key
        do {
            let state = try store.state()
            // A delayed access check must not replace, or silently save, a temporary chat.
            guard messages.isEmpty else {
                historyState.count = state.count
                if state.saving { historyIssue = "当前临时对话不会补存。新建对话后将自动保存。" }
                return
            }
            historyState = state
            // A draft typed during the check can start a new saved thread.
            // Don't overwrite the draft or put it on disk before it's sent.
            if state.saving, let id = state.current, !hasContent, canSwitchThread { try openHistory(id) }
        } catch {
            historyBlocked = true
            historyIssue = error.localizedDescription
        }
    }

    func setHistorySaving(_ saving: Bool) throws {
        guard let store = historyStore, canSwitchThread, permissionCheck?() == true else { throw CodexHistoryStore.changed }
        // The current transcript can still be temporary if access was granted
        // after a send. Start a fresh thread without rotating an already active
        // setting (and invalidating other windows on this drawing).
        let stored = try store.state()
        let state: CodexHistoryStore.State
        if stored.saving == saving {
            state = saving ? try store.select(nil,from:stored) : stored
        } else {
            state = try store.setSaving(saving,from:historyState)
        }
        // Unsent text and attachments remain in the composer on this drawing.
        resetTranscript(keepingDraft:true)
        historyState = state
    }

    func newConversation() {
        guard canSwitchThread else { return }
        do {
            if let store = historyStore, permissionCheck?() == true {
                let state = try store.state()
                historyState = state.saving ? try store.select(nil,from:state) : state
            }
            resetTranscript()
        } catch { historyIssue = error.localizedDescription }
    }

    func saveHistory() {
        guard let store = historyStore, historyState.saving, !messages.isEmpty, !historyBlocked,
              permissionCheck?() == true else { return }
        do {
            let (state,thread) = try store.save(messages.map(CodexHistoryTurn.init),replacing:historyThread,from:historyState)
            historyState = state
            historyThread = thread
            historyIssue = nil
        } catch {
            historyBlocked = (error as? CodexIssue) == CodexHistoryStore.changed
            historyIssue = error.localizedDescription
        }
    }

    /// Browsing does not select the thread, update the canvas, or authorize model context.
    func readHistory(_ id: UUID) throws -> (CodexHistoryStore.Summary,[Message]) {
        guard let store = historyStore, permissionCheck?() == true else { throw CodexHistoryStore.changed }
        let thread = try store.load(id)
        return (thread.summary, try CodexHistoryTurn.restore(thread.turns))
    }

    func openHistory(_ id: UUID, continuing version: Message? = nil) throws {
        guard let store = historyStore, canSwitchThread else { throw CodexHistoryStore.changed }
        let (summary,restored) = try readHistory(id)
        var items = restored
        if let version {
            guard let i = items.firstIndex(where:{ $0.id == version.id }), items[i].reply?.director != nil,
                  version.preview != nil, version.reply == items[i].reply,
                  items[i].route == connection.runtime.conversationScope else {
                throw CodexIssue.problem("请先切回生成这张图的服务，并等待预览就绪。")
            }
            items[i].preview = version.preview
        }
        let state = try store.state()
        historyState = state.saving ? try store.select(id,from:state) : state
        resetTranscript()
        historyThread = summary
        messages = items
        if let version { continueDrawing(version) }
    }

    func deleteHistory(_ thread: CodexHistoryStore.Summary?) throws {
        guard let store = historyStore, canSwitchThread, permissionCheck?() == true else { throw CodexHistoryStore.changed }
        let state = try store.delete(thread)
        if let current = historyThread, thread == nil || current.id == thread?.id { resetTranscript(keepingDraft:true) }
        // An action in another window cannot opt this transcript in to persistence.
        if historyState.epoch == state.epoch || messages.isEmpty { historyState = state }
        else { historyState.count = state.count }
    }

    func toggleContext(for runtime: CodexRuntime) {
        contextRoute = contextRoute == runtime.conversationScope ? nil : runtime.conversationScope
    }

    static func makePreview(_ item: Message, on canvas: CodexCanvas, style: CodexStyle? = nil,
                            palette: CodexPalette? = nil) async throws -> CodexCanvas.Preview {
        if let chart = item.mermaid { return try await canvas.preview(chart) }
        guard let graph = item.reply, !graph.nodes.isEmpty else { throw CodexHistoryStore.damaged }
        if item.template == .director || item.template == .explainer {
            return try await canvas.explainerPreview(graph,palette:palette ?? item.palette)
        }
        return try await canvas.preview(graph,style:style ?? item.style,palette:palette ?? item.palette)
    }

    /// LazyVStack asks only for visible previews. Rendering a stored version must
    /// never increment a revision, select a director base or implicitly apply it.
    func restorePreview(_ item: Message, on canvas: CodexCanvas) async {
        guard item.restored, item.preview == nil, item.canRender, permissionCheck?() == true else { return }
        let token = documentToken
        do {
            for _ in 0..<60 {
                if canvas.readyForHistory { break }
                try await Task.sleep(for:.milliseconds(100))
            }
            try Task.checkCancellation()
            guard token == documentToken else { return }
            let preview = try await Self.makePreview(item,on:canvas)
            try Task.checkCancellation()
            guard token == documentToken, permissionCheck?() == true,
                  let i = messages.firstIndex(where:{ $0.id == item.id }), messages[i].preview == nil else { return }
            messages[i].issue = nil
            messages[i].preview = preview
        } catch {
            if !Task.isCancelled, token == documentToken, let i = messages.firstIndex(where:{ $0.id == item.id }) {
                messages[i].issue = error.localizedDescription
            }
        }
    }
}
#endif
