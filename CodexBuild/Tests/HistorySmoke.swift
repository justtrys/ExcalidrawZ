// Staged only in the isolated QA application. Four separate launches on a
// disposable document and a mock executable exercise the real editor and disk.
import SwiftUI
import WebKit

extension CanvasSmoke {
    static func exerciseHistory(_ pass: String, session: CodexChatSession, canvas: CodexCanvas,
                                core: ExcalidrawCore, locks: LockedContentStateStore, render: (String,CGFloat,CGFloat) throws -> Void,
                                shot: (AnyView,String,CGFloat,CGFloat) throws -> Void, note: (String) -> Void) async throws {
        typealias Message = CodexChatSession.Message
        func check(_ condition: Bool, _ name: String) throws {
            guard condition else {
                throw CodexIssue.problem("history " + name + " " +
                    (session.historyIssue ?? session.issue ?? session.messages.last?.issue ?? ""))
            }
            note("PASS history " + name)
        }
        func wait(_ ready: () -> Bool) async throws {
            for _ in 0..<320 {
                if ready() { return }
                try await Task.sleep(for:.milliseconds(50))
            }
            throw CodexIssue.problem(session.historyIssue ?? session.issue ?? "history timed out")
        }
        guard let mock = UserDefaults.standard.string(forKey:"EZTestMock"), !mock.isEmpty else {
            throw CodexIssue.problem("history requires a mock executable")
        }
        let connection = CodexConnection.shared
        connection.backend = .codex
        connection.changeExecutable(mock)
        try await wait { !connection.loading }
        guard let model = connection.models.first(where:{ $0.supportsImages }) else {
            throw CodexIssue.problem(connection.error ?? "missing test model")
        }
        connection.select(model.model)
        let runtime = connection.runtime
        func send(_ prompt: String) async throws -> Message {
            let count = session.messages.count
            session.input = prompt
            session.send(runtime:runtime,canvas:canvas,model:model)
            try await wait { !session.busy }
            guard session.messages.count == count+1, let item = session.messages.last, item.reply != nil,
                  item.issue == nil, session.historyIssue == nil else {
                throw CodexIssue.problem(session.historyIssue ?? session.issue ?? session.messages.last?.issue ?? "missing turn")
            }
            return item
        }
        func scene() async throws -> [[String:Any]] {
            try await core.webView.callAsyncJavaScript("return window.excalidrawZHelper.getElements()",
                arguments:[:],contentWorld:.page) as? [[String:Any]] ?? []
        }
        func flush() async throws {
            try await Task.sleep(for:.milliseconds(500))
            await core.documentSyncController.flushPendingDirtySnapshot(reason:"history",force:true,expectedFileID:canvas.fileID)
            try await Task.sleep(for:.milliseconds(1250))
        }
        let privacy = AIChatPreferences.shared
        privacy.setAllowsFileAccess(true,for:canvas.fileState.currentActiveFile)
        try await wait { session.historyStore != nil }
        guard let store = session.historyStore else { throw CodexHistoryStore.damaged }
        let root = CodexHistoryStore.folder
        let fixture = UserDefaults.standard.string(forKey:"EZTestFixtures") ?? ""
        try check(root.deletingLastPathComponent().standardizedFileURL.path == URL(fileURLWithPath:fixture).standardizedFileURL.path &&
                  fixture.contains("ExcalidrawZ-QA-"),"isolated QA storage")
        let privateText = "temporary-DO-NOT-PERSIST"
        let newTitle = "订单流转与分层架构"
        switch pass {
        case "save":
            try check(session.historyState.saving && session.messages.isEmpty,"new drawings default to local history")
            try check(!FileManager.default.fileExists(atPath:root.path),"opening a drawing does not create the database")
            try render("history-default",300,730)
            let composing = CodexChatSession()
            composing.input = "draft-DO-NOT-PERSIST"
            await composing.attachHistory(to:canvas.fileState,locks:locks)
            try check(composing.historyState.saving && composing.input == "draft-DO-NOT-PERSIST" &&
                      !FileManager.default.fileExists(atPath:root.path),"access check preserves an unsent draft without storing it")
            let late = CodexChatSession()
            late.choose(.blank)
            late.input = privateText
            late.send(runtime:runtime,canvas:canvas,model:model)
            try await wait { !late.busy }
            await late.attachHistory(to:canvas.fileState,locks:locks)
            try check(!late.historyState.saving && late.messages.count == 1,
                      "access granted after sending keeps that transcript temporary")
            try late.setHistorySaving(true)
            try check(late.historyState.saving && late.messages.isEmpty && !FileManager.default.fileExists(atPath:root.path),
                      "switching a late temporary transcript back to the default never backfills it")
            session.choose(.styled(.auto))
            let sample = try Data(contentsOf:Bundle.main.url(forResource:"DirectorExample",withExtension:"png")!)
            session.images = [try CodexImage(data:sample,name:"attachment-DO-NOT-PERSIST.png")]
            _ = try await send("历史订单示例，请画一张订单流程图")
            let firstSave = try store.state()
            try check(firstSave.count == 1 && firstSave.current == session.historyThread?.id,
                      "first message saves automatically without using the switch")
            session.choose(.drawing)
            let chart = try await send("预览分层架构")
            try check(chart.mermaid != nil && chart.preview != nil,"Mermaid response is previewed before saving")
            session.choose(.blank)
            _ = try await send("保留原文 100%_exact")
            guard let saved = session.historyThread else { throw CodexHistoryStore.damaged }
            try store.rename(saved,to:newTitle)
            try check(try store.summaries(matching:"100%_exact").first?.title == newTitle,"rename and literal search")
            session.newConversation()
            session.startDrawing()
            let first = try await send("给新同事讲清楚，为什么缓存命中可以少查一次数据库。")
            guard let plan = first.reply?.director else { throw CodexHistoryStore.damaged }
            session.refine(first,title:plan.title,subtitle:plan.subtitle,focus:plan.focus,
                           palette:first.palette,pinned:["query"],canvas:canvas)
            session.apply(first,canvas:canvas,replace:false)
            try await wait { !session.busy }
            let second = try await send("补上回源。未命中时先查数据库，再写缓存，最后返回结果。")
            guard let updated = second.reply?.director else { throw CodexHistoryStore.damaged }
            session.refine(second,title:updated.title,subtitle:"未命中时多一次查库和一次写缓存。",focus:"database",
                           palette:.lagoon,pinned:["query"],canvas:canvas)
            try await wait { !session.busy }
            try check(session.messages.last?.revision == 3 && session.historyState.count == 2 &&
                      session.messages.first?.inserted != nil,"three versions, pins and two conversations")
            let body = try Data(contentsOf:root.appendingPathComponent("history.sqlite"))
            let text = String(decoding:body,as:UTF8.self)
            try check(!text.contains("DO-NOT-PERSIST") && !text.contains("excalidrawZDirector") &&
                      !text.contains("data:image") && !text.contains(canvas.fileID) && !text.contains("versionNonce"),
                      "no temporary text, draft, attachment name, path or scene in the database")
            try await flush()

        case "restore":
            try check(session.historyState.saving && session.historyState.count == 2 &&
                      session.messages.map(\.revision) == [1,2,3] && session.messages.allSatisfy(\.restored),
                      "cold launch restores the selected conversation and versions")
            try check(session.directorBase(for:runtime) == nil && session.directorContext(for:runtime).base == nil &&
                      session.messages.last?.pinned == ["query"] && session.messages.last?.palette == .lagoon,
                      "pins and palette survive without authorizing remote context")
            try await wait { session.messages.contains { $0.preview != nil } }
            try check(session.messages.first?.reply?.director?.title == session.historyThread?.title,
                      "automatic local preview and meaningful conversation title")
            let initial = try await scene()
            try check(!initial.isEmpty,"inserted graph reopened from the real drawing")
            let browser = CodexHistoryBrowser()
            browser.refresh(session)
            guard let director = browser.current, let old = browser.threads.first(where:{ $0.title == newTitle }) else {
                throw CodexHistoryStore.damaged
            }
            browser.pick(browser.turns[1])
            await browser.render(on:canvas)
            try check(browser.selected?.preview != nil && browser.selected?.revision == 2 &&
                      session.directorID == nil,"historical preview is rendered locally without selecting a base")
            let sheet = CodexHistoryView(session:session,canvas:canvas,title:"缓存查询.excalidraw",browser:browser,close:{})
            try shot(AnyView(sheet),"history-browser",746,578)
            try shot(AnyView(sheet.environment(\.colorScheme,.dark)),"history-dark",746,578)
            try render("history-narrow",260,720)
            browser.query = "未命中时先查数据库"
            browser.refresh(session)
            await browser.render(on:canvas)
            try check(browser.selected?.revision == 2 && browser.selected?.preview != nil,
                      "search refreshes the local preview even for the same version")
            browser.query = ""
            browser.refresh(session)
            let after = try await scene()
            try check(try JSONSerialization.data(withJSONObject:initial,options:[.sortedKeys]) ==
                           JSONSerialization.data(withJSONObject:after,options:[.sortedKeys]),
                      "browsing every version does not touch the canvas")
            try session.openHistory(old.id)
            let restored = session.messages
            try check(restored.count == 3 && restored[0].images.isEmpty && restored[0].omittedAttachments &&
                      restored[2].reply?.message == "保留原文 100%_exact","original text survives, original attachments do not")
            await session.restorePreview(restored[1],on:canvas)
            try check(session.messages[1].preview != nil && session.messages[1].mermaid != nil,
                      "blank-drawing Mermaid renders again after relaunch")
            let turns = CodexChatSession.history(restored,for:runtime,includingRestored:true)
            try check(CodexChatSession.history(restored,for:runtime).isEmpty && turns.count == 1 &&
                      turns[0].prompt.contains("历史订单示例") &&
                      CodexChatSession.history(restored,for:.init(backend:.works),includingRestored:true).isEmpty,
                      "context requires opt-in, skips blank and drawing, respects provider")
            session.choose(.styled(.auto))
            _ = try await send("测试历史默认隔离")
            session.toggleContext(for:runtime)
            _ = try await send("测试仅本次带入")
            try check(session.contextRoute == nil,"context opt-in is single-use")
            _ = try await send("测试历史再次隔离")
            browser.pick(browser.turns[0])
            await browser.render(on:canvas)
            try session.openHistory(director.id,continuing:browser.selected)
            try check(session.directorBase(for:runtime)?.revision == 1,"explicitly continue the first of three versions")
            let branch = try await send("补上回源，再说明命中与未命中。")
            try check(branch.revision == 4 && branch.directorParent == session.messages.first?.id &&
                      session.directorInsertion(for:branch)?.savedPlacement != nil,"branch from version one preserves the other revisions")
            session.apply(branch,canvas:canvas,replace:true)
            try await wait { !session.busy }
            try check(session.messages.last?.inserted != nil && session.messages.first?.replacedBy == branch.id &&
                      session.issue == nil,"verified in-place update after restart")
            let graph = try await scene()
            let ids = Set(graph.compactMap { $0["id"] as? String })
            try check(Set(initial.compactMap { $0["id"] as? String }).isSubset(of:ids),
                      "unchanged native IDs kept during update")
            try await flush()

        case "verify":
            try check(session.messages.map(\.revision) == [1,2,3,4] &&
                      session.currentPlacement(of:session.messages[0]).revision == 4,"replacement chain survives another relaunch")
            let last = session.messages[3]
            await session.restorePreview(last,on:canvas)
            guard let plan = last.reply?.director else { throw CodexHistoryStore.damaged }
            session.refine(session.messages[3],title:plan.title,subtitle:"保护手动编辑",focus:plan.focus,
                           palette:last.palette,pinned:last.pinned,canvas:canvas)
            try await wait { !session.busy }
            _ = try await core.webView.callAsyncJavaScript("""
                const h = window.excalidrawZHelper;
                const node = h.getElements().find(e=>e.type === "rectangle");
                return h.updateElement(node.id,{strokeColor:"#abc123"});
                """,arguments:[:],contentWorld:.page)
            try await Task.sleep(for:.milliseconds(350))
            session.apply(session.messages.last!,canvas:canvas,replace:true)
            try await wait { !session.busy }
            let edited = try await scene()
            try check(session.issue != nil && edited.contains { $0["strokeColor"] as? String == "#abc123" },
                      "manual changes prevent stale history from overwriting the drawing")
            let files = canvas.fileState
            guard let original = files.currentActiveFile else { throw CodexHistoryStore.damaged }
            let second = URL(fileURLWithPath:fixture).appendingPathComponent("second.excalidraw")
            try check(await files.requestActiveFileChange(.temporaryFile(second)),"switch to a second local drawing")
            try await wait { session.historyStore != nil && core.documentSyncController.currentLoadedFileID == second.absoluteString }
            try check(session.messages.isEmpty && session.historyState.saving && session.historyState.count == 0,
                      "a second drawing defaults on with its own empty history")
            session.choose(.blank)
            let secondCanvas = CodexCanvas(fileState:files,fileID:second.absoluteString)
            session.input = "另一张画稿的第一条对话"
            session.send(runtime:runtime,canvas:secondCanvas,model:model)
            try await wait { !session.busy }
            try check(session.historyState.count == 1 && session.historyThread != nil &&
                      session.messages.last?.reply != nil,"second drawing also saves its first message automatically")
            try session.setHistorySaving(false)
            try render("history-temporary",300,730)
            session.input = "另一张画稿的临时草稿"
            try check(await files.requestActiveFileChange(original),"switch back to first drawing")
            try await wait { session.messages.count == 5 && core.documentSyncController.currentLoadedFileID == canvas.fileID }
            try check(session.input.isEmpty && session.historyState.saving && session.messages.last?.revision == 5,
                      "returning restores only the first document and clears the other draft")
            privacy.setAllowsFileAccess(false,for:canvas.fileState.currentActiveFile)
            try await wait { session.historyStore == nil }
            try check(session.messages.isEmpty,"revoking AI access detaches the visible transcript")
            privacy.setAllowsFileAccess(true,for:canvas.fileState.currentActiveFile)
            try await wait { session.historyStore != nil && session.messages.count == 5 }
            try session.setHistorySaving(false)
            try check(!session.historyState.saving && session.messages.isEmpty,"disable saving retains the archive")
            session.choose(.blank)
            _ = try await send(privateText)
            let state = try store.state()
            let hidden = try store.summaries(matching:privateText)
            try check(!state.saving && state.count == 2 && state.current == nil && hidden.isEmpty,
                      "continued temporary messages are absent on disk")
            try check(await files.requestActiveFileChange(.temporaryFile(second)),"revisit the other drawing")
            try await wait { session.historyStore != nil && core.documentSyncController.currentLoadedFileID == second.absoluteString }
            try check(!session.historyState.saving && session.messages.isEmpty && session.historyState.count == 1,
                      "an explicit switch to temporary does not discard saved threads or reopen them")
            try check(await files.requestActiveFileChange(original),"return to temporary chat")
            try await wait { session.historyStore != nil && core.documentSyncController.currentLoadedFileID == canvas.fileID }
            try check(!session.historyState.saving && session.messages.isEmpty && session.historyState.count == 2,
                      "temporary choice and counts are independent for each drawing")
            _ = try await send(privateText)
            session.input = "draft-DO-NOT-PERSIST"
            try session.setHistorySaving(true)
            try check(session.messages.isEmpty && session.input == "draft-DO-NOT-PERSIST",
                      "returning to local saving keeps only the unsent draft")
            let list = try store.summaries()
            try session.deleteHistory(list[0])
            try check(try store.summaries().count == 1,"delete one thread only")
            try session.deleteHistory(nil)
            try check(try store.summaries().isEmpty,"clear all for the drawing")
            session.input = "未完成的问题"
            session.send(runtime:runtime,canvas:canvas,model:model)
            session.stop()
            guard let unfinished = session.historyThread else { throw CodexHistoryStore.damaged }
            session.newConversation()
            try session.openHistory(unfinished.id)
            try check(session.messages.first?.prompt == "未完成的问题" && session.messages.first?.issue != nil &&
                session.messages.first?.reply == nil,"interrupted prompt can be edited without storing raw diagnostics")
            session.input = "未发出的草稿"
            try session.deleteHistory(unfinished)
            try check(session.messages.isEmpty && session.input == "未发出的草稿","deleting the active history keeps the unsent composer")
            try session.setHistorySaving(false)
            try check(try await scene().count == edited.count,"deleting history preserves the edited canvas")
            let disk = try Data(contentsOf:root.appendingPathComponent("history.sqlite"))
            try check(!String(decoding:disk,as:UTF8.self).contains("DO-NOT-PERSIST"),"no temporary text or unsent input backfilled")

        case "temporary":
            try check(!session.historyState.saving && session.messages.isEmpty,
                      "temporary mode survives a cold launch even on a drawing with no saved conversations")
            session.choose(.blank)
            _ = try await send(privateText)
            let current = try store.state()
            try check(current.count == 0 && current.current == nil,"temporary mode still avoids writes after relaunch")
        default: throw CodexHistoryStore.damaged
        }
    }
}
