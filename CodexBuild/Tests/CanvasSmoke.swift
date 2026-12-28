// Staged only by CODEX_CANVAS_TEST=1. Run on our fixture and isolated QA library.
import SwiftUI
import WebKit
import CoreData
import Combine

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
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent("folder-test").path) {
                try await LinkedFolderSmoke.run(in: dir, note: note)
                try await LinkedFolderSmoke.checkSidebar(layout: layout, note: note)
                note("PASS done")
                exit(0)
            }
            let canvas = CodexCanvas(fileState:state,fileID:fixture.absoluteString)
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent("bridge-test").path) {
                layout.isInspectorPresented = false
                try await exerciseBridge(core: core, canvas: canvas, note: note)
                note("PASS done")
                exit(0)
            }
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent("thumbnails").path) {
                // Contact sheets use only built-in example diagrams. The ten
                // rows follow CodexStyle.recipes, at 2x sidebar resolution.
                for palette in CodexPalette.allCases {
                    let styles = CodexStyle.recipes
                    let w = 360, h = 180
                    guard let sheet = CGContext(data: nil, width: w, height: h * styles.count,
                        bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
                        throw CodexIssue.problem("thumbnail CGContext")
                    }
                    sheet.setFillColor(CGColor(gray: 1, alpha: 1))
                    sheet.fill(CGRect(x: 0, y: 0, width: w, height: h * styles.count))
                    sheet.interpolationQuality = .high
                    for (row, style) in styles.enumerated() {
                        let preview = try await canvas.preview(style.exampleDiagram, style: style, palette: palette)
                        guard let image = preview.image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                            throw CodexIssue.problem("thumbnail CGImage")
                        }
                        let scale = min(CGFloat(w)/CGFloat(image.width), CGFloat(h)/CGFloat(image.height))
                        let width = CGFloat(image.width)*scale, height = CGFloat(image.height)*scale
                        let y = CGFloat(styles.count - 1 - row) * CGFloat(h)
                        sheet.draw(image, in: CGRect(x: (CGFloat(w)-width)/2, y: y + (CGFloat(h)-height)/2,
                                                     width: width, height: height))
                    }
                    let output = dir.appendingPathComponent("recipes-" + palette.rawValue + ".jpg")
                    let bitmap = NSBitmapImageRep(cgImage: sheet.makeImage()!)
                    try bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.92])!.write(to: output)
                    note("PASS \(palette.rawValue) thumbnails")
                }
                note("PASS done")
                exit(0)
            }
            func elements() async throws -> [[String:Any]] {
                try await core.webView.callAsyncJavaScript("return window.excalidrawZHelper.getElements()",arguments:[:],contentWorld:.page) as? [[String:Any]] ?? []
            }
            func shot<Content:View>(_ view:Content,_ name:String,_ width:CGFloat,_ height:CGFloat) throws {
                let host = NSHostingView(rootView:view.frame(width:width,height:height)
                    .background(Color(nsColor:.windowBackgroundColor)))
                host.frame=NSRect(x:0,y:0,width:width,height:height)
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds) {
                    host.cacheDisplay(in:host.bounds,to:rep)
                    try rep.representation(using:.png,properties:[:])?.write(to:dir.appendingPathComponent(name+".png"))
                }
            }
            func render(_ name:String,_ width:CGFloat = 350,_ height:CGFloat = 770) throws {
                let view = CodexChatView(session:session).environmentObject(state).environmentObject(layout)
                    .environmentObject(locks)
                try shot(view,name,width,height)
            }
            layout.activeInspectorTab = .aiChat
            layout.isInspectorPresented = true
            try await Task.sleep(nanoseconds:1_000_000_000)
            if FileManager.default.fileExists(atPath:dir.appendingPathComponent("resume").path) {
                AIChatPreferences.shared.setAllowsFileAccess(true,for:state.currentActiveFile)
                let original = try await elements()
                let ids = original.compactMap { $0["id"] as? String }
                try require(!ids.isEmpty && original.allSatisfy { $0["customData"] != nil },
                            "saved director structure persists in the native file")
                _ = try await core.webView.callAsyncJavaScript("""
                    const h = window.excalidrawZHelper;
                    h.setSelectedElementIds(ids);
                    return true;
                    """,arguments:["ids":ids],contentWorld:.page)
                try await Task.sleep(nanoseconds:350_000_000)
                session.capture(canvas)
                try await waitFor { !session.capturing }
                try require(session.reference?.director != nil,"a complete reopened director selection is recognized")
                try render("director-selection",360,850)
                session.resumeDrawing(on:canvas)
                try await waitFor { !session.busy }
                guard let restored = session.messages.last, let plan = restored.reply?.director else {
                    throw CodexIssue.problem(session.issue ?? "selection recovery missing")
                }
                try require(restored.local && restored.resumed && restored.revision == 1 && restored.inserted != nil &&
                            plan.items.contains { $0.label == "用户查询" } && plan.edges.count == 5 &&
                            restored.palette == .lagoon,"resume uses live caption, real bindings and local palette")
                try render("director-recovered",360,800)
                session.refine(restored,title:plan.title,subtitle:"优先读取有效缓存，未命中时回源。",focus:plan.focus,
                               palette:.studio,pinned:[],canvas:canvas)
                try await waitFor { !session.busy }
                guard let change = session.messages.last, change.revision == 2 else {
                    throw CodexIssue.problem("no resumed revision")
                }
                session.apply(change,canvas:canvas,replace:true)
                try await waitFor { !session.busy }
                let edited = try await elements()
                try require(session.issue == nil && Set(edited.compactMap { $0["id"] as? String }) == Set(ids) &&
                            edited.contains { ($0["text"] as? String)?.contains("优先读取") == true },
                            "editing after relaunch reuses native identifiers")
                note("PASS done")
                exit(0)
            }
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
            let historyPass = dir.appendingPathComponent("history-only")
            if FileManager.default.fileExists(atPath:historyPass.path) {
                let pass = UserDefaults.standard.string(forKey:"EZTestPass") ?? ""
                try await exerciseHistory(pass,session:session,canvas:canvas,core:core,locks:locks,
                                          render:render,shot:shot,note:note)
                note("PASS done")
                exit(0)
            }
            try require(try await elements().isEmpty,"empty fixture")
            let gallery = dir.appendingPathComponent("styles")
            try FileManager.default.createDirectory(at:gallery,withIntermediateDirectories:true)
            for style in CodexStyle.recipes {
                let draft = style.exampleDiagram
                let rendered = try await canvas.preview(draft,style:style)
                let objects = try JSONSerialization.jsonObject(with:Data(rendered.elements.utf8)) as! [[String:Any]]
                let links = objects.filter { $0["type"] as? String == "arrow" }
                try require(links.count == draft.edges.count && links.allSatisfy {
                    $0["startBinding"] is [String:Any] && $0["endBinding"] is [String:Any]
                },style.rawValue+" preview bindings")
                try rendered.drawingData().write(to:gallery.appendingPathComponent(style.rawValue+".excalidraw"))
                if let tiff = rendered.image.tiffRepresentation, let bitmap = NSBitmapImageRep(data:tiff) {
                    try bitmap.representation(using:.png,properties:[:])?.write(to:gallery.appendingPathComponent(style.rawValue+".png"))
                }
            }
            func exportTest(_ draft:CodexDiagram,_ name:String,_ palette:CodexPalette = .studio) async throws {
                let rendered = try await canvas.preview(draft,palette:palette)
                guard let tiff = rendered.image.tiffRepresentation, let bitmap = NSBitmapImageRep(data:tiff) else {
                    throw CodexIssue.problem("render test")
                }
                try bitmap.representation(using:.png,properties:[:])?.write(to:dir.appendingPathComponent(name+".png"))
                try rendered.drawingData().write(to:dir.appendingPathComponent(name+".excalidraw"))
                let objects = try JSONSerialization.jsonObject(with:Data(rendered.elements.utf8)) as! [[String:Any]]
                let text = objects.compactMap { $0["text"] as? String }.joined().filter { !$0.isWhitespace }
                for node in draft.nodes {
                    for value in [node.label,node.detail ?? ""] where !value.isEmpty {
                        guard text.contains(value.filter { !$0.isWhitespace }) else { throw CodexIssue.problem("missing label in "+name) }
                    }
                }
                let ids = objects.compactMap { $0["id"] as? String }
                try require(Set(ids).count == objects.count,name+" preserves IDs, labels and details")
            }
            var long = CodexStyle.architecture.exampleDiagram
            var longNodes = long.nodes
            longNodes[1] = .init(id:"1",label:"国际化协议转换与请求校验",shape:.rectangle,color:.blue,column:1,row:0,
                                 detail:"Authentication & rate limits")
            longNodes[2] = .init(id:"2",label:"从多份向量索引中并行检索",shape:.rectangle,color:.green,column:2,row:0,
                                 detail:"Top-k 召回与去重合并")
            longNodes[3] = .init(id:"3",label:"引用是否可用？",shape:.diamond,color:.orange,column:2,row:1,
                                 detail:"检查文档状态")
            long = CodexDiagram(message:"",nodes:longNodes,edges:long.edges,title:"跨语言文档查询与问答（体验版）",
                                subtitle:"显示检索与引用路径，帮助用户核对答案及来源",layout:.architecture,
                                groups:["请求入口","鉴权、协议转换与请求管理","检索与答案生成","原始数据与索引"])
            try await exportTest(long,"long-architecture",.lagoon)
            long.layout = .mind
            try await exportTest(long,"long-mind",.clay)
            try await exportTest(CodexStyle.flow.exampleDiagram,"monochrome",.monochrome)
            try await exportTest(CodexStyle.paper.exampleDiagram,"print-paper",.monochrome)
            if let sample = try? Data(contentsOf:dir.appendingPathComponent("saved-render.json")) {
                try await exportTest(CodexDiagram.decode(sample),"saved-render")
            }
            // Exercise the same native renderer for the learning gallery and the chat.
            func exportLesson(_ graph:CodexDiagram,_ name:String) async throws {
                let preview = try await canvas.explainerPreview(graph,palette:.studio)
                guard let tiff = preview.image.tiffRepresentation, let bitmap = NSBitmapImageRep(data:tiff) else {
                    throw CodexIssue.problem("blank technical explainer preview")
                }
                try bitmap.representation(using:.png,properties:[:])?.write(to:dir.appendingPathComponent(name+".png"))
                try preview.drawingData().write(to:dir.appendingPathComponent(name+".excalidraw"))
                let elements = try JSONSerialization.jsonObject(with:Data(preview.elements.utf8)) as! [[String:Any]]
                let arrows = elements.filter { $0["type"] as? String == "arrow" }
                let text = elements.compactMap { $0["text"] as? String }.joined().filter { !$0.isWhitespace }
                let retained = graph.nodes.flatMap { [$0.label,$0.detail ?? ""] } + graph.edges.map(\.label)
                try require(retained.filter { !$0.isEmpty }.allSatisfy { text.contains($0.filter { !$0.isWhitespace }) }
                    && arrows.count == graph.edges.count && arrows.allSatisfy {
                        $0["startBinding"] is [String:Any] && $0["endBinding"] is [String:Any]
                    },name+" native text, directions and bindings")
            }
            for lesson in CodexExplainer.layouts {
                try await exportLesson(CodexExplainer.example(lesson),"lesson-" + lesson.rawValue)
            }
            if let input = UserDefaults.standard.string(forKey:"EZTestFixtures"), !input.isEmpty {
                let folder = URL(fileURLWithPath:input,isDirectory:true)
                let plans = try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)
                    .filter { $0.lastPathComponent.hasSuffix(".plan.json") }
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
                for path in plans {
                    let name = path.deletingPathExtension().deletingPathExtension().lastPathComponent
                    try await exportLesson(CodexDiagram.decode(Data(contentsOf:path)),name)
                }
            }
            if FileManager.default.fileExists(atPath:dir.appendingPathComponent("gallery-only").path) {
                note("PASS done")
                exit(0)
            }
            let mock = UserDefaults.standard.string(forKey: "EZTestMock") ?? ""
            let liveCLI = FileManager.default.fileExists(atPath:dir.appendingPathComponent("live-cli").path)
            let connection = CodexConnection.shared
            let worksCLI = FileManager.default.fileExists(atPath:dir.appendingPathComponent("live-works").path)
            connection.backend = worksCLI ? .works : .codex
            try require(liveCLI || worksCLI || !mock.isEmpty, "runtime fixture configured")
            connection.changeExecutable((liveCLI || worksCLI) ? "" : mock)
            try await waitFor(ticks:620) { !connection.loading }
            if let error = connection.error { throw CodexIssue.problem(error) }
            connection.select("")
            connection.chooseEffort("")
            session.choose(.styled(.auto))
            note("CLI: "+connection.version+" · \(connection.models.count) models")
            guard let model = connection.models.first(where:{ $0.isDefault && $0.supportsImages }) ?? connection.models.first(where: { $0.supportsImages }) else {
                throw CodexIssue.problem("missing vision model")
            }
            connection.select(model.model)
            if model.efforts.contains("medium") { connection.chooseEffort("medium") }
            let cli = connection.runtime
            try require(cli.model == model.model,"model from runtime catalog selected in chat")
            for palette in CodexPalette.allCases {
                await CodexGallery.shared.loadThumbnails(palette)
                try require(CodexGallery.shared.thumbnails[palette]?.count == CodexStyle.recipes.count,
                            palette.rawValue + " bundled template thumbnails")
            }
            _ = try await CodexGallery.shared.render(.init(style: .platform, palette: .studio), canvas: canvas)
            try render("welcome")
            try render("narrow",260,670)
            try require(Bundle.main.url(forResource:"DirectorExample",withExtension:"png")
                        .flatMap { NSImage(contentsOf:$0) } != nil,"director example bundled for What's New")
            let guide = Bundle.main.url(forResource:"GettingStarted",withExtension:"txt")
            let guideText = try guide.map { try String(contentsOf:$0,encoding:.utf8) } ?? ""
            let appVersion = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""
            try require(!appVersion.isEmpty && guideText.hasPrefix("ExcalidrawZ Codex " + appVersion + " "),
                        "bundled guide matches the app version")
            try shot(WhatsNewView(),"whats-new",720,720)
            try shot(CodexSettings(),"settings",576,534)
            try shot(CodexGallerySheet(template:.styled(.platform),canvas:canvas,use:{_,_,_ in}),"gallery",906,692)
            try shot(CodexGallerySheet(template:.blank,canvas:nil,use:{_,_,_ in}),"blank-sheet",906,565)
            try shot(CodexGallerySheet(template:.drawing,canvas:nil,use:{_,_,_ in}),"drawing-sheet",906,565)
            if !worksCLI && !liveCLI {
                try await exerciseDirector(session,canvas:canvas,core:core,runtime:cli,model:model,output:dir,
                                           render:render,shot:shot,note:note)
                if FileManager.default.fileExists(atPath:dir.appendingPathComponent("director-only").path) {
                    let demo = try CodexDirector.compose(CodexDirector.example)
                    let board = try await canvas.explainerPreview(demo,palette:.lagoon)
                    _ = try await canvas.apply(board,replacing:nil)
                    try await Task.sleep(nanoseconds:400_000_000)
                    _ = try await core.webView.callAsyncJavaScript("""
                        const h = window.excalidrawZHelper;
                        const text = h.getElements().find(e=>e.text==="发起查询");
                        return h.updateElement(text.id,{text:"用户查询",originalText:"用户查询"});
                        """,arguments:[:],contentWorld:.page)
                    try await Task.sleep(nanoseconds:400_000_000)
                    await core.documentSyncController.flushPendingDirtySnapshot(reason:"director",force:true,expectedFileID:fixture.absoluteString)
                    try await Task.sleep(nanoseconds:1_500_000_000)
                    note("PASS done")
                    exit(0)
                }
                session.choose(.explainer)
                _ = try await CodexGallery.shared.render(.init(style:.flow,palette:.studio,explainer:true),canvas:canvas)
                try shot(CodexGallerySheet(template:.explainer,canvas:canvas,use:{_,_,_ in}),"lesson-gallery",906,642)
                let example = try CodexExplainer.example(.flow)
                session.input = String(decoding:try JSONEncoder().encode(example),as:UTF8.self)
                try require(session.canPreviewPlan,"explainer accepts local JSON")
                // This backend cannot send without a selected model. A recognized
                // plan must use only the local path even for keyboard submission.
                try render("lesson-paste")
                session.send(runtime:CodexRuntime(backend:.works),canvas:canvas,palette:.studio)
                try await waitFor { !session.busy }
                guard let local = session.messages.last, local.preview != nil else {
                    throw CodexIssue.problem(session.messages.last?.issue ?? "missing local explainer preview")
                }
                let history = CodexChatSession.history(session.messages,for:cli)
                let blankCanvas = try await elements().isEmpty
                try require(local.local && history.isEmpty && blankCanvas,"local explainer stays out of history and leaves canvas untouched")
                try render("lesson-local")
                session.redraw(local,as:.auto,palette:.monochrome,on:canvas)
                try await waitFor { !session.busy }
                guard let recolored = session.messages.last, recolored.palette == .monochrome, recolored.style == .auto
                else { throw CodexIssue.problem("technical explainer lost after recoloring") }
                session.apply(recolored,canvas:canvas,replace:false)
                try await waitFor { !session.busy }
                try await Task.sleep(nanoseconds:380_000_000)
                let active = try await elements()
                let lessonLinks = active.filter { $0["type"] as? String == "arrow" }
                try require(lessonLinks.count == example.edges.count && lessonLinks.allSatisfy {
                    $0["startBinding"] is [String:Any] && $0["endBinding"] is [String:Any]
                },"explainer preview inserted with native endpoint bindings")
                try await core.performUndo()
                try await Task.sleep(nanoseconds:450_000_000)
                try require(try await elements().isEmpty,"single undo removes complete explainer")
                try await core.performRedo()
                try await Task.sleep(nanoseconds:380_000_000)
                let moved = try await core.webView.callAsyncJavaScript("""
                    const h = window.excalidrawZHelper;
                    const list = h.getElements();
                    const link = list.find(e=>e.type==="arrow" && e.startBinding && e.endBinding);
                    const owner = list.find(e=>e.id===link?.startBinding?.elementId);
                    const caption = list.find(e=>e.containerId===owner?.id && e.type==="text");
                    if (!link || !owner || !caption) return "missing";
                    const original = [owner.x,caption.x,link.x+link.points[0][0]];
                    h.setSelectedElementIds([owner.id]);
                    await new Promise(done=>setTimeout(done,160));
                    const target = document.querySelector(".excalidraw canvas") || document.body;
                    for (const type of ["keydown","keyup"])
                        target.dispatchEvent(new KeyboardEvent(type,{key:"ArrowRight",code:"ArrowRight",
                            keyCode:39,which:39,shiftKey:true,bubbles:true,cancelable:true}));
                    await new Promise(done=>setTimeout(done,260));
                    const now = new Map(h.getElements().map(e=>[e.id,e]));
                    const arrow = now.get(link.id);
                    const dx = now.get(owner.id).x-original[0], tx = now.get(caption.id).x-original[1];
                    const ax = arrow.x+arrow.points[0][0]-original[2];
                    return dx>0 && Math.abs(dx-tx)<1 && Math.abs(dx-ax)<2 &&
                        arrow.startBinding?.elementId===owner.id ? "ok" : JSON.stringify([dx,tx,ax]);
                    """,arguments:[:],contentWorld:.page) as? String
                try require(moved == "ok","moving a node also moves its caption and arrow endpoint · \(moved ?? "no result")")
                try await core.performUndo()
                try await Task.sleep(nanoseconds:350_000_000)
                try await core.performUndo()
                try await Task.sleep(nanoseconds:350_000_000)
                try require(try await elements().isEmpty,"undo the move and insertion independently")
                var broken = try CodexExplainer.example(.experiment)
                broken.groups = []
                session.input = String(decoding:try JSONEncoder().encode(broken),as:UTF8.self)
                session.previewPlan(on:canvas,palette:.studio)
                try await waitFor { !session.busy }
                let safe = try await elements().isEmpty
                try require(session.messages.last?.issue != nil && session.messages.last?.preview == nil && safe,
                            "malformed explainer is recoverable and never applied")
                session.clear()
                session.choose(.explainer)
                session.input = "讲解偏好是如何写入和读取的"
                session.send(runtime:cli,canvas:canvas,model:model)
                try await waitFor { !session.busy }
                try require(session.messages.last?.preview != nil && session.messages.last?.reply == example,
                            "mock model returns an editable explainer through the structured chat route")
                try render("lesson-chat")
                session.clear()
                session.choose(.explainer)
                session.input = "预览分层架构"
                session.send(runtime:cli,canvas:canvas,model:model)
                try await waitFor { !session.busy }
                try require(session.messages.last?.mermaid != nil && session.messages.last?.preview != nil,
                            "explainer recovers a single Mermaid reply instead of displaying raw code")
                session.clear()
                session.choose(.styled(.auto))
                let text = "  项目 A\n    保留缩进，还有 {\"mode\":\"test\"}  \n"
                session.input = text
                session.choose(.styled(.paper), fill:CodexStyle.paper.example)
                try require(session.input.contains(CodexStyle.paper.example), "deliberate template fill")
                session.choose(.blank)
                try require(session.input.utf8.elementsEqual(text.utf8), "blank removes only unchanged example and keeps exact draft")
                session.choose(.styled(.flow), fill:"模板")
                session.input += "手动改过"
                session.choose(.blank)
                try require(session.input == text + "\n模板手动改过", "blank never deletes a manually edited example")
                session.clear()
                session.choose(.blank, fill:"")
                try require(session.input.isEmpty && !session.hasContent, "empty template adds no text or newline")
                try render("blank")
                try render("blank-narrow",260,670)
                let anotherWindow = CodexChatSession()
                try require(anotherWindow.template == .blank, "new chat remembers the blank choice")
                anotherWindow.choose(.styled(.paper))
                try require(session.template == .blank && connection.template == .styled(.paper), "another window cannot add a style to an open blank chat")
                session.input = text
                try shot(CodexOriginalSheet(session:session,destination:"Codex"),"blank-inspect",560,400)
                session.send(runtime:cli,canvas:canvas,direction:"never transmit",model:model)
                try await waitFor { !session.busy }
                guard let raw = session.messages.last, let literal = raw.reply?.message else {
                    throw CodexIssue.problem(session.messages.last?.issue ?? "no raw reply")
                }
                try require(literal.utf8.elementsEqual(text.utf8) && raw.prompt.utf8.elementsEqual(text.utf8)
                            && raw.preview == nil && raw.template == .blank, "raw chat preserves whitespace and disables drawing output")
                try require(CodexChatSession.history(session.messages,for:cli).isEmpty, "no raw text forwarded to later template turns")
                try render("blank-reply")
                session.restore(raw,as:.drawing)
                try require(connection.template == .drawing && session.input == text && session.messages.count == 1,
                            "drawing conversion restores the source without sending")
                session.send(runtime:cli,canvas:canvas,direction:"never transmit",model:model)
                try await waitFor { !session.busy }
                let untouched = try await elements().isEmpty
                try require(session.messages.last?.preview != nil && untouched,
                            "blank drawing keeps editable preview and leaves canvas untouched")
                session.restore(raw)
                try require(connection.template == .blank && session.input == text,"retry restores original mode and text")
                session.clear()
                session.choose(.drawing)
                session.input = "预览分层架构"
                session.send(runtime:cli,canvas:canvas,model:model)
                try await waitFor { !session.busy }
                guard let chart = session.messages.last, let preview = chart.preview, let source = chart.mermaid else {
                    throw CodexIssue.problem(session.messages.last?.issue ?? "missing Mermaid preview")
                }
                try require(try await elements().isEmpty,"Mermaid preview leaves canvas untouched")
                try render("mermaid")
                try preview.drawingData().write(to:dir.appendingPathComponent("mermaid.excalidraw"))
                try preview.image.tiffRepresentation?.write(to:dir.appendingPathComponent("mermaid.tiff"))
                session.apply(chart,canvas:canvas,replace:false)
                try await waitFor { !session.busy }
                try await Task.sleep(nanoseconds:500_000_000)
                let chartItems = try await elements()
                let labels = chartItems.compactMap { $0["text"] as? String }.joined(separator:" ")
                let links = chartItems.filter { $0["type"] as? String == "arrow" }
                try require(["服务入口","Library Services","借阅服务","Book Inventory","读者登记","馆藏盘点"]
                    .allSatisfy { labels.contains($0) } && labels.contains("图书馆读者服务\nReaders") &&
                    !labels.contains("<br") && !labels.contains("<b>"),
                    "nested groups and Chinese multiline labels inserted as editable text")
                try require(links.count == 6 && links.allSatisfy { $0["startBinding"] is [String:Any] && $0["endBinding"] is [String:Any] },
                            "Mermaid group and node arrows retain both bindings")
                try await core.performUndo()
                try await Task.sleep(nanoseconds:500_000_000)
                try require(try await elements().isEmpty,"one undo removes the complete Mermaid insertion")
                session.input = source.source
                try render("mermaid-paste")
                session.previewLocally(on:canvas)
                try await waitFor { !session.busy }
                try require(session.messages.last?.local == true && session.messages.last?.preview != nil &&
                            CodexChatSession.history(session.messages,for:cli).isEmpty,"pasted flowchart gets private local preview")
                session.input = "flowchart TD\nA[未完成"
                session.previewLocally(on:canvas)
                try await waitFor { !session.busy }
                let stillEmpty = try await elements().isEmpty
                try require(session.messages.last?.issue != nil && session.messages.last?.preview == nil && stillEmpty,
                            "invalid flowchart is recoverable and never applied")
                session.input = "flowchart LR\n" + (1...49).map { "N\($0)[节点\($0)]" }.joined(separator:"\n")
                session.previewLocally(on:canvas)
                try await waitFor { !session.busy }
                try require(session.messages.last?.issue?.contains("48") == true && session.messages.last?.preview == nil,
                            "oversized flowchart cannot enter the preview")
                session.clear()
                session.choose(.styled(.auto))
            }
            let prefs = AIChatPreferences.shared
            prefs.setAllowsFileAccess(false,for:state.currentActiveFile)
            var refusedSelection = false
            do { _ = try await canvas.prepareSelection() } catch is CodexIssue { refusedSelection = true }
            prefs.setAllowsFileAccess(true,for:state.currentActiveFile)
            try require(refusedSelection,"AI read permission protects selection mode")
            try require(!(try await canvas.prepareSelection()),"selection mode activates before a marquee")

            // A dense draft must survive marquee selection as a whole, with
            // compact context and intact arrow bindings after replacement.
            let dense = CodexStyle.platform.exampleDiagram
            let densePreview = try await canvas.preview(dense,style:.platform)
            let artwork = try JSONSerialization.jsonObject(with:Data(densePreview.elements.utf8)) as! [[String:Any]]
            let boundArrows = Set(artwork.filter { $0["type"] as? String == "arrow" }.compactMap { $0["id"] as? String })
            let texts = artwork.filter { boundArrows.contains($0["containerId"] as? String ?? "") }
            let shifted = texts.filter { abs(($0["labelPosition"] as? Double ?? 0.5)-0.5) > 0.05 }
            try require(shifted.count >= 2 && texts.count == dense.edges.filter { !$0.label.isEmpty }.count,
                        "routed labels move away from crossings and stay bound")
            let denseStamp = try await canvas.apply(densePreview,replacing:nil)
            try await Task.sleep(nanoseconds:520_000_000)
            let dispatch = try await core.webView.callAsyncJavaScript("""
                const sample = window.excalidrawZHelper.getElements();
                const messages = [];
                const helper = {currentFileId:"one",sendMessage:m => messages.push(m)};
                for (let i=0; i<120; ++i) window.__ezNotifySelectedIDs(helper, sample);
                helper.currentFileId = "two";
                window.__ezNotifySelectedIDs(helper, sample);
                window.__ezNotifySelectedIDs(helper, []);
                window.__ezNotifySelectedIDs(helper, []);
                return messages.length === 3 &&
                    messages[0].data.length === sample.length &&
                    messages[0].data.every((item, index) => Object.keys(item).length === 1 && item.id === sample[index].id) &&
                    messages[1].event === "didSelectElements" && messages[2].event === "didUnselectAllElements";
                """,arguments:[:],contentWorld:.page) as? Bool
            try require(dispatch == true, "120 identical paints use one ID-only selection event, file change and clear preserved")
            try require(!core.selectedElementIDs.isEmpty, "native inspector receives the real canvas selection")
            let grid = try await canvas.captureSelection()
            try require(grid.canReplace && grid.pixels != nil && grid.count > 120 &&
                        grid.context.utf8.count < 32_000 && dense.nodes.allSatisfy { grid.context.contains($0.label) },
                        "dense selection retains labels and screenshot without decorative strokes")
            let alternate = try await canvas.preview(dense,style:.dataflow,palette:.lagoon)
            let swapped = try await canvas.apply(alternate,replacing:grid.stamp)
            try require(!swapped.isEmpty && swapped != denseStamp,"dense replacement retains editable native elements")
            try await Task.sleep(nanoseconds:450_000_000)
            try await core.performUndo()
            try await Task.sleep(nanoseconds:500_000_000)
            try require(try await elements().contains { $0["text"] as? String == dense.title },"undo dense replacement")
            try await core.performUndo()
            try await Task.sleep(nanoseconds:500_000_000)
            try require(try await elements().isEmpty,"undo dense insert leaves empty fixture")
            if worksCLI {
                note("Testing Works dense prompt")
                let graph = try await cli.generate(prompt:CodexStyle.platform.example,history:[],selection:nil,template:.styled(.platform))
                try JSONEncoder().encode(graph).write(to:dir.appendingPathComponent("works-graph.json"))
                try await exportTest(graph,"works-platform")
                try require(graph.layout == .platform && graph.groups?.count == 3 && graph.nodes.count >= 12 &&
                            Set(graph.nodes.map(\.column)).count == 4 && !graph.edges.isEmpty,
                            "Works generates a three-panel architecture with \(graph.nodes.count) nodes and \(graph.edges.count) edges")
            }

            // These four labels are NOT in the request. The live run must read
            // them from pixels rendered in our isolated fixture.
            let labels = ["下单","支付","发货","签收"]
            let nodes = labels.enumerated().map { index,text in
                CodexDiagram.Node(id:"n\(index)",label:text,shape:.rectangle,
                                  color:index == 3 ? .green : .blue,column:index,row:0)
            }
            let edges = (0..<3).map { CodexDiagram.Edge(from:"n\($0)",to:"n\($0+1)",label:"") }
            let source = try await canvas.preview(CodexDiagram(message:"",nodes:nodes,edges:edges))
            let imageURL = dir.appendingPathComponent("fixture.png")
            guard let tiff = source.image.tiffRepresentation, let bitmap = NSBitmapImageRep(data:tiff),
                  let data = bitmap.representation(using:.png,properties:[:]) else {
                throw CodexIssue.problem("fixture image")
            }
            try data.write(to:imageURL)
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let editor = CodexPromptEditor.Editor(frame:.init(x:0,y:0,width:230,height:46))
            editor.isRichText = false
            editor.addImages = session.add
            board.setString("普通文本",forType:.string)
            try require(!editor.accept(board),"plain paste remains text")
            board.clearContents()
            board.setData(data,forType:.png)
            let localWindow = NSWindow(contentRect:editor.bounds,styleMask:.borderless,backing:.buffered,defer:false)
            localWindow.isReleasedWhenClosed = false
            localWindow.contentView = editor
            _ = localWindow.makeFirstResponder(editor)
            editor.pasteboard = board
            func command(_ key:String,_ code:UInt16) -> NSEvent {
                NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,timestamp:0,
                                 windowNumber:localWindow.windowNumber,context:nil,characters:key,
                                 charactersIgnoringModifiers:key,isARepeat:false,keyCode:code)!
            }
            try require(editor.performKeyEquivalent(with:command("v",9)),"Command-V on a screenshot uses attachments")
            var submits = 0
            editor.submit = { submits += 1 }
            editor.setMarkedText("han",selectedRange:NSRange(location:3,length:0),
                                 replacementRange:NSRange(location:NSNotFound,length:0))
            _ = editor.performKeyEquivalent(with:command("\r",36))
            try require(editor.hasMarkedText() && submits == 0,"IME composition prevents premature send")
            editor.unmarkText()
            _ = editor.performKeyEquivalent(with:command("\r",36))
            try require(submits == 1,"Command-Return submits exactly once")
            localWindow.close()
            try await waitFor(ticks:60) { !session.importing }
            try require(session.images.count == 1,"pasted PNG is previewable")
            session.images.removeAll()
            session.drop([NSItemProvider(object:imageURL as NSURL)])
            try await waitFor(ticks:60) { !session.importing }
            try require(session.images.count == 1,"file drop loads an image")
            if !worksCLI && !liveCLI {
                let picture = CodexChatSession()
                picture.images = session.images
                picture.choose(.blank)
                picture.send(runtime:cli,canvas:canvas,model:model)
                try await waitFor { !picture.busy }
                try require(picture.messages.first?.prompt == "" && picture.messages.first?.reply?.message == "image only",
                            "blank image attachment never synthesizes a redraw request")
            }
            if let textOnly = connection.models.first(where: { !$0.supportsImages }) {
                session.send(runtime:cli,canvas:canvas,model:textOnly)
                try require(session.issue != nil && session.messages.isEmpty && session.images.count == 1,
                            "text-only model blocks images without losing draft")
                session.issue = nil
            }
            session.input = "按参考图重绘，保持横向排列、原有的 4 个节点及 3 条箭头。不要添加分支。"
            try render("image")
            session.choose(.styled(.flow))
            session.send(runtime:cli,canvas:canvas,model:model)
            layout.isInspectorPresented = false
            try await Task.sleep(nanoseconds:300_000_000)
            layout.isInspectorPresented = true
            try await waitFor { !session.busy }
            guard let first=session.messages.last, let preview=first.preview, let initial=first.reply else {
                throw CodexIssue.problem(session.messages.last?.issue ?? "no preview")
            }
            try require(try await elements().isEmpty,"preview leaves scene untouched")
            try require(labels.allSatisfy { word in initial.nodes.contains { $0.label.contains(word) } },"vision returned four reference labels")
            let other = CodexRuntime(model:"other/vision",backend:.works)
            let peers = [CodexRuntime(backend:.codex),other].filter { $0.conversationScope != cli.conversationScope }
            try require(CodexChatSession.history(session.messages,for:cli).count == 1 &&
                        peers.allSatisfy { CodexChatSession.history(session.messages,for:$0).isEmpty },
                        "unrelated runtime or Works provider never receives the previous turn")
            try render("conversation")
            session.redraw(first,as:.timeline,on:canvas)
            try await waitFor { !session.busy }
            try require(session.messages.last?.style == .timeline && (session.messages.last?.preview?.elements ?? "") != preview.elements,
                        "restyle preview without a model call")
            try require(try await elements().isEmpty,"changing style does not edit canvas")
            session.redraw(first,as:.flow,on:canvas)
            try await waitFor { !session.busy }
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
            let selected = try await canvas.captureSelection()
            try require(selected.context.contains("支付") && !selected.context.contains("file:///"),"selection includes labels, excludes file path")
            try require(selected.thumbnail != nil && selected.pixels != nil && selected.canReplace,"complete selection has a thumbnail and is replaceable")
            if !worksCLI && !liveCLI {
                let pinnedOnly = CodexChatSession()
                pinnedOnly.reference = selected
                pinnedOnly.choose(.blank)
                pinnedOnly.send(runtime:cli,canvas:canvas,model:model)
                try await waitFor { !pinnedOnly.busy }
                try require(pinnedOnly.messages.first?.prompt == "" && pinnedOnly.messages.first?.reply?.message == selected.context,
                            "explicit blank selection sends exactly its data with no edit instruction")
            }
            _ = try await core.webView.callAsyncJavaScript("""
                const h = window.excalidrawZHelper;
                const link = h.getElements().find(e=>e.type==="arrow");
                h.setSelectedElementIds([link.startBinding.elementId]);
                return true;
                """,arguments:[:],contentWorld:.page)
            try await Task.sleep(nanoseconds:400_000_000)
            let partial = try await canvas.captureSelection()
            try require(partial.count == 1 && !partial.canReplace && !partial.context.contains("签收"),"partial selection omits other nodes, cannot break external bindings")
            try await canvas.reveal(selected.stamp)
            try await Task.sleep(nanoseconds:500_000_000)
            try await core.performUndo()
            try await Task.sleep(nanoseconds:600_000_000)
            try require(try await elements().isEmpty,"one undo removes entire insert")
            try await core.performRedo()
            try await Task.sleep(nanoseconds:600_000_000)
            try require(try await elements().count == inserted.count,"one redo restores insert")
            try await canvas.reveal(selected.stamp)
            try await Task.sleep(nanoseconds:350_000_000)
            try require(try await canvas.prepareSelection(),"selection after reveal is available to chat")
            _ = try await core.webView.callAsyncJavaScript("""
                window.excalidrawZHelper.setSelectedElementIds([]);return true;
                """,arguments:[:],contentWorld:.page)
            try await Task.sleep(nanoseconds:350_000_000)
            session.waitingForSelection = true
            try await canvas.reveal(selected.stamp)
            try await waitFor(ticks:90) { !session.waitingForSelection && !session.capturing }
            try require(session.reference != nil,"live selection observer freezes next marquee")
            guard let pinned = session.reference, pinned.canReplace else {
                throw CodexIssue.problem(session.issue ?? "no selection card")
            }
            try await canvas.reveal(partial.stamp)
            try await Task.sleep(nanoseconds:400_000_000)
            try require(session.reference?.stamp == pinned.stamp && pinned.count > 1,"pinned reference survives a different canvas selection")
            session.withSnapshot = true
            session.input = "给上一版加上支付失败分支，失败后走取消订单。保留成功路径。"
            try render("pinned")
            try render("pinned-narrow",260,725)
            session.choose(.styled(.flow))
            session.send(runtime:cli,canvas:canvas,model:model)
            try await waitFor { !session.busy }
            guard let second=session.messages.last, let next=second.preview else {
                throw CodexIssue.problem(session.messages.last?.issue ?? "no revision")
            }
            try next.image.tiffRepresentation?.write(to:dir.appendingPathComponent("revision.tiff"))
            try next.drawingData().write(to:dir.appendingPathComponent("export.excalidraw"))
            try render("followup",365,1040)
            try require(second.reference?.stamp == pinned.stamp && second.withSnapshot,"message targets original citation")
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
            try require(revised.contains { ($0["text"] as? String)?.contains("取消") == true } && revised.allSatisfy { !oldIDs.contains($0["id"] as? String ?? "") },"follow-up replaces only previous generated elements")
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
            // Selecting an embedded picture includes only its cropped, rasterized
            // pixels. Source image data and document paths must stay out of JSON.
            _ = try await core.webView.callAsyncJavaScript("""
                const h = window.excalidrawZHelper;
                const fileId = "qa_0001", now = Date.now();
                h._api.addFiles([{id:fileId,dataURL:"data:image/png;base64,"+png,mimeType:"image/png",created:now,lastRetrieved:now}]);
                const image = h.createImage({x:600,y:900,fileId,width:600,height:80,status:"saved"});
                h.addElements(image,{captureUpdate:"IMMEDIATELY"});
                h.setSelectedElementIds([image[0].id]);
                return true;
                """,arguments:["png":data.base64EncodedString()],contentWorld:.page)
            try await Task.sleep(nanoseconds:550_000_000)
            let picture = try await canvas.captureSelection()
            try require(picture.includesImage && (picture.pixels?.count ?? 0) > 1800 &&
                        !picture.context.contains("data:image") && !picture.context.contains("file:") &&
                        !picture.context.contains("qa_0001"),"embedded image selection exports pixels only")
            try picture.pixels?.write(to:dir.appendingPathComponent("picture.png"))
            try await core.performUndo()
            try await Task.sleep(nanoseconds:500_000_000)
            try require(try await elements().count == revised.count,"fixture picture removed by one undo")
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

    /// Exercise the real WebKit message handler without depending on display
    /// refresh rate. Check event counts and final state, never a timing budget.
    private static func exerciseBridge(core: ExcalidrawCore, canvas: CodexCanvas,
                                       note: (String) -> Void) async throws {
        let draft = try await canvas.preview(CodexStyle.platform.exampleDiagram, style: .platform)
        _ = try await canvas.apply(draft, replacing: nil)
        try await Task.sleep(nanoseconds: 1_300_000_000)
        core.webView.window?.orderOut(nil)
        try await Task.sleep(nanoseconds: 800_000_000)

        func cpuTime() -> Double {
            var time = timespec()
            clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &time)
            return Double(time.tv_sec) + Double(time.tv_nsec) / 1e9
        }

        var changes = 0
        var selections = 0
        let viewObserver = core.objectWillChange.sink { _ in changes += 1 }
        let selectionObserver = core.$selectedElementIDs.dropFirst().sink { _ in selections += 1 }
        defer {
            selectionObserver.cancel()
            viewObserver.cancel()
        }

        guard let ids = try await core.webView.callAsyncJavaScript("""
            const items = window.excalidrawZHelper.getElements().filter(e => !e.isDeleted);
            window.qaItems = items;
            window.qaBridge = {
                currentFileId: "benchmark", sends: 0,
                sendMessage(message) {
                    if (message.event === "didSelectElements") ++this.sends;
                    window.webkit.messageHandlers.excalidrawZ.postMessage(message);
                }
            };
            return items.map(e => e.id);
            """, arguments: [:], contentWorld: .page) as? [String], ids.count > 120 else {
            throw CodexIssue.problem("Missing dense bridge fixture")
        }

        for trial in 0...3 {
            let count = trial == 0 ? 4 : 120
            let base = 29000 + 1000 * trial
            let lastX = Double(base + count - 1)
            _ = try await core.webView.callAsyncJavaScript("""
                window.qaBridge.sends = 0;
                window.__ezNotifySelectedIDs(window.qaBridge, []);
                return true;
                """, arguments: [:], contentWorld: .page)
            try await Task.sleep(nanoseconds: 300_000_000)
            guard core.selectedElementIDs.isEmpty else { throw CodexIssue.problem("Selection clear failed") }

            changes = 0
            selections = 0
            let start = ProcessInfo.processInfo.systemUptime
            let before = cpuTime()
            let sent = try await core.webView.callAsyncJavaScript("""
                const helper = window.qaBridge;
                for (let i = 0; i < count; ++i) {
                    window.__ezNotifySelectedIDs(helper, window.qaItems);
                    helper.sendMessage({event: "onCameraChanged",
                        data: {scrollX: base + i, scrollY: 300 - i, zoom: 1.2}});
                }
                return helper.sends;
                """, arguments: ["count": count, "base": base], contentWorld: .page) as? Int
            while (core.cameraState.scrollX != lastX || core.selectedElementIDs.count != ids.count)
                    && ProcessInfo.processInfo.systemUptime - start < 10 {
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
            let cpu = (cpuTime() - before) * 1000
            note(String(format: "PERF bridge trial %d items=%d events=%d sends=%d selections=%d changes=%d wall=%.2fms cpu=%.2fms",
                        trial, ids.count, count, sent ?? -1, selections, changes, elapsed, cpu))
            guard core.selectedElementIDs == ids, core.cameraState.scrollX == lastX,
                  core.cameraState.scrollY == Double(301 - count), core.cameraState.zoom == 1.2 else {
                throw CodexIssue.problem("Bridge lost selection IDs or the final viewport")
            }
            // Allow unrelated changes in the test window, but a camera move
            // must never invalidate the entire view for each input event.
            guard sent == 1, selections == 1, trial == 0 || changes < count else {
                throw CodexIssue.problem("Duplicate selection or per-frame view notifications")
            }
        }
        note("PASS one selection update and final viewport across repeated WebKit events")
    }
}
