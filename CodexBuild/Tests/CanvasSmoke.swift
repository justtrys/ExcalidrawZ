// Staged only by CODEX_CANVAS_TEST=1. Run on our fixture and isolated QA library.
import SwiftUI
import WebKit
import CoreData

@MainActor
enum CanvasSmoke {
    static var started = false
    static func run(_ state: FileState, _ layout: LayoutState, _ session: CodexChatSession,
                    _ locks: LockedContentStateStore) async {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("QA")
        let fixture = dir.appendingPathComponent("Codex Flow.excalidraw")
        guard Bundle.main.bundleIdentifier == "io.github.justtrys.ExcalidrawZCodex.qa",
              state.currentActiveFile?.id == fixture.absoluteString, !started else { return }
        started = true
        var log = ""
        func note(_ s:String) {
            log += s + "\n"
            try? log.write(to:dir.appendingPathComponent("report.txt"),atomically:true,encoding:.utf8)
        }
        func waitFor(ticks:Int = 2500,_ condition: () -> Bool) async throws {
            for i in 0..<ticks {
                if [25,80,170].contains(i) {
                    let c = state.excalidrawWebCoordinator
                    note("loading core=\(c != nil) pending=\(c?.documentSyncController.hasPendingFileLoad == true) ready=\(c?.isDocumentLoaded == true) busy=\(session.progress ?? "-")")
                    if let c, c.documentSyncController.hasPendingFileLoad {
                        let diagnostic = try? await c.webView.callAsyncJavaScript("""
                            const status = await Promise.race([
                                new Promise(done => requestAnimationFrame(() => done("frame"))),
                                new Promise(done => setTimeout(() => done("no frame"), 400))
                            ]);
                            return [document.visibilityState, status, window.excalidrawZHelper.getElements().length].join(" ");
                            """,arguments:[:],contentWorld:.page)
                        note("WebKit: \(diagnostic as? String ?? "not ready")")
                    }
                }
                if condition() { return }
                try await Task.sleep(nanoseconds:100_000_000)
            }
            throw CodexIssue.problem("Timed out")
        }
        func require(_ ok:Bool,_ description:String) throws {
            if !ok { throw CodexIssue.problem(description) }
            note("PASS "+description)
        }
        do {
            note("Start")
            try await waitFor(ticks:240) { state.excalidrawWebCoordinator?.documentSyncController.currentLoadedFileID == fixture.absoluteString }
            guard let core = state.excalidrawWebCoordinator else { return }
            note("loaded")
            let canvas = CodexCanvas(fileState:state,fileID:fixture.absoluteString)
            func elements() async throws -> [[String:Any]] {
                try await core.webView.callAsyncJavaScript("return window.excalidrawZHelper.getElements()",arguments:[:],contentWorld:.page) as? [[String:Any]] ?? []
            }
            func render(_ name:String) throws {
                let view = CodexChatView(session:session).environmentObject(state).environmentObject(layout)
                    .environmentObject(locks).frame(width:350,height:770).background(Color(nsColor:.windowBackgroundColor))
                let host = NSHostingView(rootView:view)
                host.frame=NSRect(x:0,y:0,width:350,height:770)
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds) {
                    host.cacheDisplay(in:host.bounds,to:rep)
                    try rep.representation(using:.png,properties:[:])?.write(to:dir.appendingPathComponent(name+".png"))
                }
            }
            layout.activeInspectorTab = .aiChat
            layout.isInspectorPresented = true
            try await Task.sleep(nanoseconds:1_000_000_000)
            if FileManager.default.fileExists(atPath:dir.appendingPathComponent("reopen").path) {
                let saved = try await elements()
                try require(saved.contains { ($0["text"] as? String)?.contains("取消") == true },"reopened revision contains cancellation")
                let arrows = saved.filter { ($0["type"] as? String) == "arrow" }
                try require(arrows.count >= 4 && arrows.allSatisfy { $0["startBinding"] is [String:Any] && $0["endBinding"] is [String:Any] },"reopened arrow bindings")
                if let key = try? String(contentsOf:dir.appendingPathComponent("library-id"),encoding:.utf8) {
                    // Switching a file in an occluded window must not depend on
                    // WebKit delivering requestAnimationFrame callbacks.
                    let window = core.webView.window
                    if FileManager.default.fileExists(atPath:dir.appendingPathComponent("occlude").path) {
                        window?.orderOut(nil)
                        try await Task.sleep(nanoseconds:500_000_000)
                        note("Testing background load")
                    }
                    guard let uuid = UUID(uuidString:key), let file = try PersistenceController.shared.findFile(id:uuid),
                          await state.requestActiveFileChange(.file(file)) else { throw CodexIssue.problem("library reopen failed") }
                    try await waitFor(ticks:240) { state.excalidrawWebCoordinator?.documentSyncController.currentLoadedFileID == key }
                    window?.orderFront(nil)
                    let labels = try await state.excalidrawWebCoordinator?.webView.callAsyncJavaScript("""
                        return window.excalidrawZHelper.getElements().map(e => e.text || "").join(" ");
                        """,arguments:[:],contentWorld:.page) as? String
                    try require(labels?.contains("取消") == true && labels?.contains("原有图形") == true,
                                "reopened library drawing contains both original and generated content")
                }
                note("PASS done")
                exit(0)
            }
            try require(try await elements().isEmpty,"empty fixture")
            try render("welcome")
            let mock = dir.appendingPathComponent("mock-codex")
            let liveCLI = FileManager.default.fileExists(atPath:dir.appendingPathComponent("live-cli").path)
            let cli = CodexRuntime(executable:liveCLI ? "" : mock.path)
            note("CLI: "+(try await cli.check()))
            session.input = "画一张横向的订单流程图，下单、支付、发货、签收，四个节点用箭头依次连接。"
            session.send(runtime:cli,canvas:canvas)
            layout.isInspectorPresented = false
            try await Task.sleep(nanoseconds:300_000_000)
            layout.isInspectorPresented = true
            try await waitFor { !session.busy }
            guard let first=session.messages.last, let preview=first.preview, let initial=first.reply else {
                throw CodexIssue.problem(session.messages.last?.issue ?? "no preview")
            }
            try require(try await elements().isEmpty,"preview leaves scene untouched")
            try render("conversation")
            try preview.image.tiffRepresentation?.write(to:dir.appendingPathComponent("diagram.tiff"))
            try preview.elements.write(to:dir.appendingPathComponent("preview.json"),atomically:true,encoding:.utf8)
            session.apply(first,canvas:canvas,replace:false)
            try await waitFor { !session.busy }
            try await Task.sleep(nanoseconds:650_000_000)
            if let issue = session.issue { throw CodexIssue.problem(issue) }
            let inserted = try await elements()
            let arrows=inserted.filter { ($0["type"] as? String)=="arrow" }
            try require(inserted.count >= 11 && arrows.count == 3,"4 shapes, labels and 3 arrows")
            try require(arrows.allSatisfy { $0["startBinding"] is [String:Any] && $0["endBinding"] is [String:Any] },"both endpoints bound")
            let selection=try await canvas.selection()
            try require(selection.contains("支付") && !selection.contains("file:///"),"selection includes labels, excludes file path")
            try await core.performUndo()
            try await Task.sleep(nanoseconds:600_000_000)
            try require(try await elements().isEmpty,"one undo removes entire insert")
            try await core.performRedo()
            try await Task.sleep(nanoseconds:600_000_000)
            try require(try await elements().count == inserted.count,"one redo restores insert")
            session.input = "给上一版加上支付失败分支，失败后走取消订单。保留成功路径。"
            session.send(runtime:cli,canvas:canvas)
            try await waitFor { !session.busy }
            guard let second=session.messages.last, let next=second.preview else {
                throw CodexIssue.problem(session.messages.last?.issue ?? "no revision")
            }
            try next.image.tiffRepresentation?.write(to:dir.appendingPathComponent("revision.tiff"))
            try next.drawingData().write(to:dir.appendingPathComponent("export.excalidraw"))
            try render("followup")
            if let stamp = session.lastInsert {
                try stamp.write(to:dir.appendingPathComponent("stamp.json"),atomically:true,encoding:.utf8)
            }
            let live = try await elements()
            try JSONSerialization.data(withJSONObject:live).write(to:dir.appendingPathComponent("live.json"))
            session.apply(second,canvas:canvas,replace:true)
            try await waitFor { !session.busy }
            if let issue = session.issue { throw CodexIssue.problem(issue) }
            try await Task.sleep(nanoseconds:900_000_000)
            let revised = try await elements()
            let oldIDs = Set(inserted.compactMap { $0["id"] as? String })
            try require(revised.count > inserted.count && revised.allSatisfy { !oldIDs.contains($0["id"] as? String ?? "") },"follow-up replaces only previous generated elements")
            try await core.performUndo()
            try await Task.sleep(nanoseconds:600_000_000)
            try require(try await elements().count == inserted.count,"undo revision restores initial draft")
            try await core.performRedo()
            try await Task.sleep(nanoseconds:600_000_000)
            try require(try await elements().count == revised.count,"redo revision restores new draft")
            if let last = session.lastInsert {
                let unused = try await canvas.preview(initial)
                _ = try await core.webView.callAsyncJavaScript("""
                    const h = window.excalidrawZHelper;
                    const e = h.getElements().find(e => e.type !== "text" && e.type !== "arrow");
                    return h.updateElement(e.id,{strokeColor:"#abcdef"});
                    """,arguments:[:],contentWorld:.page)
                try await Task.sleep(nanoseconds:500_000_000)
                var blocked = false
                do { _ = try await canvas.apply(unused,replacing:last) }
                catch is CodexIssue { blocked = true }
                try require(blocked,"manually changed drawing cannot be replaced")
                try require(try await elements().contains { ($0["strokeColor"] as? String) == "#abcdef" },"manual edit preserved")
                try await core.performUndo()
                try await Task.sleep(nanoseconds:600_000_000)
            }
            await core.documentSyncController.flushPendingDirtySnapshot(reason:"test",force:true,expectedFileID:fixture.absoluteString)
            try await Task.sleep(nanoseconds:1_500_000_000)

            // Use the same path as the + button to exercise a library drawing
            // with pre-existing user content. No additional model call is made.
            let db = PersistenceController.shared
            let context = db.container.viewContext
            guard let group = try db.getDefaultGroup(context:context) else { throw CodexIssue.problem("no QA group") }
            let fileObject = try await state.createNewFile(in:group.objectID,context:context)
            guard case .file(let file) = state.currentActiveFile, file.objectID == fileObject,
                  let id = file.id?.uuidString else { throw CodexIssue.problem("no QA drawing") }
            try await waitFor(ticks:240) { state.excalidrawWebCoordinator?.documentSyncController.currentLoadedFileID == id }
            try require(session.messages.isEmpty && session.lastInsert == nil,"file switch clears conversation and insertion state")
            var refused = false
            do { _ = try await canvas.apply(preview,replacing:nil) }
            catch is CodexIssue { refused = true }
            try require(refused,"stale proposal cannot target another file")
            guard let newCore = state.excalidrawWebCoordinator else { throw CodexIssue.problem("no QA editor") }
            let library = CodexCanvas(fileState:state,fileID:id)
            _ = try await newCore.webView.callAsyncJavaScript("""
                const h = window.excalidrawZHelper;
                const existing = h.createElements([{type:"rectangle",x:700,y:200,width:170,height:80,
                    backgroundColor:"#abcdef",label:{text:"原有图形"}}],{regenerateIds:true});
                h.addElements(existing,{captureUpdate:"IMMEDIATELY"});
                return true;
                """,arguments:[:],contentWorld:.page)
            try await Task.sleep(nanoseconds:400_000_000)
            let fresh = try await library.preview(initial)
            let stamp = try await library.apply(fresh,replacing:nil)
            try await Task.sleep(nanoseconds:600_000_000)
            _ = try await library.apply(next,replacing:stamp)
            try await Task.sleep(nanoseconds:600_000_000)
            await newCore.documentSyncController.flushPendingDirtySnapshot(reason:"testLibrary",force:true,expectedFileID:id)
            try await Task.sleep(nanoseconds:1_500_000_000)
            let content = try await file.loadContent()
            let scene = try JSONSerialization.jsonObject(with:content) as? [String:Any]
            let visible = (scene?["elements"] as? [[String:Any]] ?? []).filter { ($0["isDeleted"] as? Bool) != true }
            try require(visible.contains { ($0["text"] as? String) == "原有图形" },"unrelated content survives replacement")
            try require(visible.contains { ($0["text"] as? String)?.contains("取消") == true && ($0["x"] as? Double ?? 0) > 870 },"library drawing saved to the right of original")
            try id.write(to:dir.appendingPathComponent("library-id"),atomically:true,encoding:.utf8)
            note("PASS done")
        } catch { note("FAIL "+String(describing:error)+" "+error.localizedDescription) }
        exit(log.contains("PASS done") ? 0 : 1)
    }
}
