#if os(macOS) && CODEX_DESKTOP
import SwiftUI

@MainActor
final class CodexChatSession: ObservableObject {
    struct Message: Identifiable {
        let id = UUID()
        let prompt: String
        let attached: Bool
        var reply: CodexDiagram?
        var preview: CodexCanvas.Preview?
        var applied = false
        var issue: String?
    }
    @Published var input = ""
    @Published var attachSelection = false
    @Published private(set) var messages = [Message]()
    @Published private(set) var progress: String?
    @Published private(set) var applying = false
    @Published private(set) var lastInsert: String?
    @Published var issue: String?
    private var work: Task<Void, Never>?
    private var requestID = UUID()
    var busy: Bool { progress != nil }

    func clear() {
        stop()
        messages.removeAll()
        input = ""
        issue = nil
        lastInsert = nil
        attachSelection = false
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

    func send(runtime: CodexRuntime, canvas: CodexCanvas) {
        let prompt = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !prompt.isEmpty else { return }
        guard prompt.count <= 8000 else { issue = "请将消息缩短至 8,000 字以内。"; return }
        let attached = attachSelection
        let history = messages.compactMap { item in
            item.reply.map { CodexRuntime.Turn(prompt:item.prompt,reply:$0) }
        }
        issue = nil
        input = ""
        attachSelection = false
        messages.append(Message(prompt:prompt,attached:attached))
        let index = messages.count-1
        let token = UUID()
        requestID = token
        progress = attached ? "正在读取选区…" : "Codex 正在思考…"
        work = Task {
            defer { if requestID == token { progress = nil; work = nil } }
            do {
                let context = attached ? try await canvas.selection() : nil
                try Task.checkCancellation()
                progress = "Codex 正在思考…"
                let response = try await runtime.generate(prompt:prompt,history:history,selection:context)
                try Task.checkCancellation()
                guard canvas.fileState.currentActiveFile?.id == canvas.fileID else { return }
                if !response.nodes.isEmpty {
                    progress = "正在绘制预览…"
                    let preview = try await canvas.preview(response)
                    try Task.checkCancellation()
                    messages[index].preview = preview
                }
                messages[index].reply = response
            } catch {
                if token == requestID {
                    messages[index].issue = error.localizedDescription
                }
            }
        }
    }

    func apply(_ message: Message, canvas: CodexCanvas, replace: Bool) {
        guard !busy, !message.applied, let preview = message.preview,
              messages.contains(where: { $0.id == message.id && !$0.applied }),
              !replace || lastInsert != nil else { return }
        let prior = replace ? lastInsert : nil
        issue = nil
        applying = true
        progress = replace ? "正在替换上一版…" : "正在插入画布…"
        let token = UUID()
        requestID = token
        work = Task {
            defer { if requestID == token { applying = false; progress = nil; work = nil } }
            do {
                try Task.checkCancellation()
                let stamp = try await canvas.apply(preview,replacing:prior)
                guard requestID == token, let i = messages.firstIndex(where: { $0.id == message.id }) else { return }
                lastInsert = stamp
                messages[i].applied = true
            } catch {
                if requestID == token { issue = error.localizedDescription }
            }
        }
    }
}
#endif
