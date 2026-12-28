// Included only in the isolated QA app. All model responses come from mock-codex.
import SwiftUI
import WebKit

extension CanvasSmoke {
    static func exerciseDirector(_ session: CodexChatSession, canvas: CodexCanvas, core: ExcalidrawCore,
                                 runtime: CodexRuntime, model: CodexModel, output: URL,
                                 render: (String,CGFloat,CGFloat) throws -> Void,
                                 shot: (AnyView,String,CGFloat,CGFloat) throws -> Void,
                                 note: (String) -> Void) async throws {
        typealias Message = CodexChatSession.Message
        func check(_ ok: Bool, _ description: String) throws {
            guard ok else { throw CodexIssue.problem("director " + description + " " +
                (session.issue ?? session.messages.last?.issue ?? "")) }
            note("PASS director " + description)
        }
        func settle() async throws {
            for _ in 0..<320 {
                if !session.busy { return }
                try await Task.sleep(nanoseconds:50_000_000)
            }
            throw CodexIssue.problem("director timed out")
        }
        func send(_ text: String) async throws -> Message {
            let count = session.messages.count
            session.input = text
            session.send(runtime:runtime,canvas:canvas,model:model)
            try await settle()
            try check(session.messages.count == count+1,"one send adds one message")
            return session.messages[count]
        }
        func apply(_ item: Message, replacing: Bool) async throws -> Message {
            session.apply(item,canvas:canvas,replace:replacing)
            try await settle()
            try await Task.sleep(nanoseconds:350_000_000)
            guard let updated = session.messages.first(where:{ $0.id == item.id }), updated.inserted != nil else {
                throw CodexIssue.problem(session.issue ?? "missing director insertion")
            }
            return updated
        }
        func elements() async throws -> [[String:Any]] {
            try await core.webView.callAsyncJavaScript("return window.excalidrawZHelper.getElements()",
                arguments:[:],contentWorld:.page) as? [[String:Any]] ?? []
        }
        func undo() async throws {
            try await core.performUndo()
            try await Task.sleep(nanoseconds:450_000_000)
        }
        session.startDrawing()
        await CodexGallery.shared.loadDirectorExample(on:canvas)
        try check(CodexGallery.shared.directorExample != nil,"welcome uses the native example without reading the canvas")
        try render("director-start",350,780)
        try render("director-narrow",260,680)
        session.tryDirector(on:canvas)
        try await settle()
        let empty = try await elements()
        try check(session.messages.last?.local == true && session.messages.last?.preview != nil && empty.isEmpty,
                  "offline walkthrough makes a preview without inserting")
        try render("director-example",350,800)
        session.clear()
        let first = try await send("给新同事讲清楚，为什么缓存命中可以少查一次数据库。")
        guard let plan = first.reply?.director, first.preview != nil else {
            throw CodexIssue.problem(first.issue ?? "missing initial plan")
        }
        try check(first.revision == 1 && first.directorParent == nil && plan.focus == "hit",
                  "semantic plan has one focus and a version")
        try check(CodexChatSession.history(session.messages,for:runtime).isEmpty &&
                  session.directorBase(for:CodexRuntime(model:"other/v1",backend:.works)) == nil,
                  "provider and non-director history isolated")
        try render("director-first",350,790)
        session.refine(first,title:plan.title,subtitle:plan.subtitle,focus:plan.focus,palette:first.palette,
                       pinned:["query"],canvas:canvas)
        try check(session.messages.count == 1 && session.directorContext(for:runtime).pinned == ["query"],
                  "pinning protects a node without a new model request")
        let onCanvas = try await apply(first,replacing:false)
        let initial = try await elements()
        try check(initial.count == onCanvas.placedRoles.count && !initial.isEmpty,"all flow elements mapped to semantic roles")
        // Add an independent board after the first. A revision of the first must
        // never target this newer insertion.
        session.startDrawing()
        let question = try await send("比较两组耗时")
        try check(question.preview == nil && session.directorQuestion(for:runtime)?.id == question.id &&
                  session.directorBase(for:runtime) == nil,"new board asks only for missing evidence")
        let timing = try await send("分别是 7 秒和 4 秒")
        try check(timing.preview != nil && timing.reply?.layout == .timeline && timing.revision == 1 &&
                  session.directorQuestion(for:runtime) == nil,"follow-up answers the clarification")
        let other = try await apply(timing,replacing:false)
        let beforeRevision = try await elements()
        session.continueDrawing(onCanvas)
        let second = try await send("补上回源。未命中时先查数据库，再写缓存，最后返回结果。")
        guard let next = second.reply?.director, let preview = second.preview else {
            throw CodexIssue.problem(second.issue ?? "missing revision")
        }
        try check(second.revision == 2 && second.pinned == ["query"] && second.changes.contains { $0.contains("新增") }
            && session.directorInsertion(for:second)?.id == first.id,"revision follows selected branch across boards")
        try check(try await elements().count == beforeRevision.count,"revision is preview-only until applied")
        try preview.drawingData().write(to:output.appendingPathComponent("director.excalidraw"))
        if let tiff = preview.image.tiffRepresentation, let bitmap = NSBitmapImageRep(data:tiff) {
            try bitmap.representation(using:.png,properties:[:])?.write(to:output.appendingPathComponent("director-board.png"))
        }
        try shot(AnyView(CodexDirectorEditor(item:second,plan:next,canvas:canvas,session:session)),"director-editor",775,528)
        try shot(AnyView(CodexDirectorComparison(previous:onCanvas,current:second)),"director-compare",850,510)
        let updated = try await apply(second,replacing:true)
        let after = try await elements()
        let ids = Set(after.compactMap { $0["id"] as? String })
        try check(after.count == ids.count && onCanvas.placedRoles.allSatisfy { updated.placedRoles[$0.key] == $0.value } &&
                  Set(other.placedRoles.values).isSubset(of:ids),"in-place revision reuses native IDs and keeps other board")
        let arrows = after.filter { $0["type"] as? String == "arrow" }
        try check(arrows.count == next.edges.count && arrows.allSatisfy { arrow in
            ["startBinding","endBinding"].allSatisfy { k in
                guard let id = (arrow[k] as? [String:Any])?["elementId"] as? String else { return false }
                return ids.contains(id)
            }
        },"all new and reused arrows are still attached")
        try await undo()
        let restored = try await elements()
        try check(Set(restored.compactMap { $0["id"] as? String }) == Set(beforeRevision.compactMap { $0["id"] as? String }) &&
                  restored.contains { ($0["text"] as? String)?.contains("不用再次查库") == true },
                  "one undo restores initial labels, IDs and unrelated content")
        try await core.performRedo()
        try await Task.sleep(nanoseconds:450_000_000)
        try check(try await elements().count == after.count,"redo restores the revision")
        session.refine(updated,title:next.title,subtitle:"缓存失效才需要回源查询。",focus:"database",
                       palette:.lagoon,pinned:["query"],canvas:canvas)
        try await settle()
        guard let third = session.messages.last else { throw CodexIssue.problem("missing local revision") }
        try check(third.local && third.revision == 3 && third.preview != nil && third.reply?.director?.focus == "database" &&
                  second.reply?.director?.focus == "hit","local refocus preserves the prior preview")
        let final = try await apply(third,replacing:true)
        try check(final.placedRoles == updated.placedRoles,"third revision binds to actual IDs after undo and redo")
        try check(session.currentPlacement(of:first).id == final.id && session.currentPlacement(of:other).id == other.id,
                  "older branches resolve the latest copy without targeting a separate insert")
        let failed = try await send("测试缺失")
        try check(failed.issue != nil && session.directorBase(for:runtime)?.id == final.id,
                  "invalid response keeps the last usable drawing")
        session.refine(final,title:next.title,subtitle:next.subtitle,focus:"write",palette:.studio,pinned:[],canvas:canvas)
        try await settle()
        guard let fourth = session.messages.last else { throw CodexIssue.problem("missing fourth revision") }
        _ = try await core.webView.callAsyncJavaScript("""
            const h = window.excalidrawZHelper;
            const node = h.getElements().find(e => ids.includes(e.id) && e.type === "rectangle");
            return h.updateElement(node.id,{strokeColor:"#abcdef"});
            """,arguments:["ids":Array(final.placedRoles.values)],contentWorld:.page)
        try await Task.sleep(nanoseconds:400_000_000)
        session.apply(fourth,canvas:canvas,replace:true)
        try await settle()
        let manual = try await elements()
        try check(session.issue != nil && manual.contains { $0["strokeColor"] as? String == "#abcdef" },
                  "manual edits block an in-place update")
        // Undo the manual edit, two in-place revisions and two independent inserts.
        for _ in 0..<5 { try await undo() }
        try check(try await elements().isEmpty,"independent changes undo cleanly")
        session.clear()
        try check(session.directorID == nil && session.directorQuestionID == nil,"clearing discards drawing context")

        // Full capacity with bound text on each link exceeds the primitive
        // reference budget. A complete director board can still be resumed.
        var sections = [CodexDirector.Section](), links = [CodexDiagram.Edge]()
        for row in 0..<8 {
            var items = [CodexDirector.Item]()
            for column in 0..<6 {
                let i = row*6+column
                items.append(.init(id:"s\(i)",label:"阶段 \(i)",detail:"核对条件",shape:.rectangle))
                for gap in [1,6] where i+gap < 48 && links.count<72 {
                    links.append(.init(from:"s\(i)",to:"s\(i+gap)",label:"继续"))
                }
            }
            sections.append(.init(name:"分组 \(row)",nodes:items))
        }
        let large = CodexDirector.Plan(title:"分步检查",subtitle:"核对转移条件",message:"PRIVATE_FIXTURE",
                                      relation:.sequence,focus:"s1",headers:[],sections:sections,edges:links)
        let draft = try CodexDirector.compose(large)
        let full = try await canvas.explainerPreview(draft,palette:.studio)
        _ = try await canvas.apply(full,replacing:nil)
        try await Task.sleep(nanoseconds:500_000_000)
        AIChatPreferences.shared.setAllowsFileAccess(true,for:canvas.fileState.currentActiveFile)
        let selection = try await canvas.captureSelection()
        try check(selection.director?.graph.nodes.count == 48 && selection.director?.graph.edges.count == 72 &&
                  selection.context.utf8.count <= 32_000 && !selection.context.contains("excalidrawZDirector") &&
                  !selection.context.contains("PRIVATE_FIXTURE") && !selection.stamp.contains("PRIVATE_FIXTURE"),
                  "full-size board restores within selection budget without exposing private metadata")
        try await undo()
        try check(try await elements().isEmpty,"dense fixture is one edit")
    }
}
