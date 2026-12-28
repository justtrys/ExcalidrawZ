#if os(macOS) && CODEX_DESKTOP
import SwiftUI
import AppKit

/// The inspector can be closed while work is running. Everything that belongs
/// to one document stays here, never in shared runtime preferences.
@MainActor
final class CodexChatSession: ObservableObject {
    struct Message: Identifiable {
        let id = UUID()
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
    private var work: Task<Void,Never>?
    private var requestID = UUID()
    private var importTask: Task<Void,Never>?
    private var captureTask: Task<Void,Never>?
    private var documentToken = UUID()

    var busy: Bool { progress != nil }
    var hasImages: Bool { !images.isEmpty || (reference?.pixels != nil && withSnapshot) }
    var hasContent: Bool { !input.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || !images.isEmpty || reference != nil }

    func clear() {
        documentToken = UUID()
        stop()
        importTask?.cancel()
        importing = false
        images = []
        removeReference()
        messages.removeAll()
        beforeExample = nil
        input = ""
        issue = nil
        lastInsert = nil
        directorID = nil
        directorQuestionID = nil
    }

    func stop() {
        requestID = UUID()
        work?.cancel()
        work = nil
        if progress != nil, let last = messages.last, last.reply == nil, last.issue == nil {
            messages[messages.count-1].issue = "已停止生成"
        }
        progress = nil
        applying = false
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
            directorID = message.directorParent
            directorQuestionID = nil
        }
        input = message.prompt
        images = message.images
        reference = message.reference
        withSnapshot = message.withSnapshot
        waitingForSelection = false
        issue = nil
    }

    static func history(_ messages: [Message], for runtime: CodexRuntime) -> [CodexRuntime.Turn] {
        let route = runtime.conversationScope
        // A raw turn stays private to that send, even after switching back
        // to a style that normally includes previous turns.
        return messages.filter { !$0.local && $0.route == route && !$0.template.isBlank && $0.template != .director }.compactMap { item in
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
        let history = template.isBlank || template == .director ? [] : Self.history(messages,for:runtime)
        issue = nil
        input = ""
        images = []
        removeReference()
        messages.append(item)
        let index = messages.count-1
        let token = UUID()
        requestID = token
        progress = template == .director ? (base == nil ? "正在提炼主线与重点…" : "正在调整第 \(base?.revision ?? 1) 版…")
            : runtime.backend.title + (hasVisuals(item) ? " 正在读图…" : " 正在思考…")
        work = Task {
            defer { if requestID == token { progress = nil; work = nil } }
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
        guard let graph = messages[i].reply else { return }
        let preview: CodexCanvas.Preview
        if let chart = messages[i].mermaid {
            progress = "正在转换 Mermaid…"
            preview = try await canvas.preview(chart)
        } else if messages[i].template == .director {
            progress = "正在安排空间、检查重点与连线…"
            preview = try await canvas.explainerPreview(graph,palette:palette)
        } else if messages[i].template == .explainer {
            progress = "正在检查图稿并排版…"
            preview = try await canvas.explainerPreview(graph,palette:palette)
        } else {
            progress = "正在绘制预览…"
            preview = try await canvas.preview(graph,style:style,palette:palette)
        }
        try Task.checkCancellation()
        guard requestID == token else { return }
        messages[i].preview = preview
        if let plan = graph.director {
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
        messages[i].issue = nil
    }

    func redraw(_ message: Message, as style: CodexStyle, palette: CodexPalette? = nil, on canvas: CodexCanvas) {
        guard !busy, message.template != .director || message.preview == nil,
              let graph = message.reply, !graph.nodes.isEmpty || message.mermaid != nil,
              let i = messages.firstIndex(where:{ $0.id == message.id }) else { return }
        let token = UUID()
        requestID = token
        progress = "正在绘制预览…"
        issue = nil
        work = Task {
            defer { if requestID == token { progress = nil; work = nil } }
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
              current.inserted == nil, let preview = current.preview else { return }
        let ancestor = replace ? directorInsertion(for:current) : nil
        let prior = replace ? (ancestor?.inserted ?? current.reference?.stamp ??
            (current.template == .director ? nil : lastInsert)) : nil
        let reuse = preview.identities(reusing:ancestor?.placedRoles ?? [:])
        if replace {
            guard prior != nil, ancestor != nil || current.reference?.canReplace != false else {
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
            defer { if requestID == token { applying = false; progress = nil; work = nil } }
            do {
                if replace && (current.reference != nil || ancestor?.reference != nil) { try await canvas.ensureReadable() }
                try Task.checkCancellation()
                let stamp = try await canvas.apply(preview,replacing:prior,reuse:reuse)
                guard requestID == token, let i = messages.firstIndex(where: { $0.id == current.id }) else { return }
                if current.template != .director { lastInsert = stamp }
                messages[i].inserted = stamp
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
        return messages.first { $0.id == id && $0.directorBoard == item.directorBoard && $0.preview != nil }
    }

    /// Revising an older preview may branch the story. If its canvas copy
    /// has since been updated, use the most recent verified stamp of that
    /// copy. A separately inserted copy never joins this chain.
    func currentPlacement(of item: Message) -> Message {
        var latest = messages.first { $0.id == item.id } ?? item
        while let id = latest.replacedBy,
              let next = messages.first(where:{ $0.id == id && $0.inserted != nil && $0.directorBoard == item.directorBoard }) {
            latest = next
        }
        return latest
    }

    func directorInsertion(for item: Message) -> Message? {
        guard item.template == .director else { return nil }
        var ancestor = directorParent(of:item)
        while let parent = ancestor {
            if parent.inserted != nil { return currentPlacement(of:parent) }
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

    /// An explicit, complete selection is the only way to reconnect to a
    /// saved drawing. Nothing is sent until the user requests a revision.
    func resumeDrawing(on canvas: CodexCanvas) {
        guard !busy, !capturing, !importing, let selected = reference,
              selected.fileID == canvas.fileID, let source = selected.director, selected.canReplace else { return }
        let token = UUID()
        let scope = connection.runtime.conversationScope
        requestID = token
        issue = nil
        progress = "正在本地恢复选中的图…"
        work = Task {
            defer { if requestID == token { progress = nil; work = nil } }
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
#endif
