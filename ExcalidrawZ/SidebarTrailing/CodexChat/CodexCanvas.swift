#if os(macOS) && CODEX_DESKTOP
import AppKit
import WebKit

/// All checks and mutations are performed on the active editor, never over MCP.
/// A draft owns only the elements that it inserted in this conversation.
@MainActor
struct CodexCanvas {
    let fileState: FileState
    let fileID: String

    struct Preview {
        let image: NSImage
        let elements: String
        var checks: [String] = []
        var roles: [String:String] = [:]

        /// Only IDs that the app assigned to matching semantic roles may be
        /// reused. Neither the model nor a pasted document supplies canvas IDs.
        func identities(reusing previous: [String:String]) -> [String:String] {
            var reuse = [String:String]()
            for (role,id) in roles {
                if let old = previous[role] { reuse[id] = old }
            }
            return reuse
        }

        /// Export only the proposed elements, never the source document or chat.
        func drawingData() throws -> Data {
            let scene: [String: Any] = [
                "type": "excalidraw", "version": 2, "source": "https://excalidraw.com",
                "elements": try JSONSerialization.jsonObject(with: Data(elements.utf8)),
                "appState": ["viewBackgroundColor": "#ffffff"], "files": [String: Any]()
            ]
            return try JSONSerialization.data(withJSONObject: scene, options: [.sortedKeys])
        }
    }

    private func editor() throws -> ExcalidrawCore {
        guard let active = fileState.currentActiveFile, active.id == fileID, !active.isInTrash,
              fileState.aiChatSession == nil,
              let core = fileState.excalidrawWebCoordinator,
              core.documentSyncController.currentLoadedFileID == fileID,
              !core.documentSyncController.hasPendingFileLoad, !core.webView.isLoading else {
            throw CodexIssue.problem("画布尚未就绪或文件已切换，请在当前文件中重试。")
        }
        if case .collaborationFile = active {
            throw CodexIssue.problem("请在本地文件中使用 AI 绘图。")
        }
        return core
    }

    struct Selection: Identifiable {
        let id = UUID()
        let fileID: String
        let ids: [String]
        let count: Int
        let summary: String
        let context: String
        let stamp: String
        let thumbnail: NSImage?
        let pixels: Data?
        let includesImage: Bool
        let canReplace: Bool
        var director: CodexExplainer.Recovery? = nil
    }

    func ensureReadable() async throws {
        let active = fileState.currentActiveFile
        guard active?.id == fileID, AIChatPreferences.shared.allowsFileAccess(for: active),
              await LockedContentAIGuard.canAIRead(activeFile: active),
              AIChatPreferences.shared.allowsFileAccess(for: fileState.currentActiveFile) else {
            throw CodexIssue.problem("此文件受保护或已关闭 AI 访问，无法附加选区。")
        }
        _ = try editor()
    }

    /// An explicit "引用选区" can be pressed before or after marquee selection.
    /// Switching tools never reads the rest of the scene into native code.
    func prepareSelection() async throws -> Bool {
        try await ensureReadable()
        let core = try editor()
        let result = try await core.webView.callAsyncJavaScript("""
            const h = window.excalidrawZHelper;
            if (h.currentFileId !== target || !h._api) return null;
            if (h.getSelectedElementIds().length) return true;
            h._api.setActiveTool({type:"selection"});
            return false;
            """,arguments:["target":fileID],contentWorld:.page)
        guard let selected = result as? Bool else { throw CodexIssue.problem("请等待画布载入完成。") }
        return selected
    }

    func captureSelection() async throws -> Selection {
        try await ensureReadable()
        let core = try editor()
        let raw = try await core.webView.callAsyncJavaScript(Self.signatureCode + """
            const h = window.excalidrawZHelper;
            if (h.currentFileId !== target) return null;
            const all = h.getElements();
            const ids = new Set(h.getSelectedElementIds());
            const selected = all.filter(e => ids.has(e.id) || ids.has(e.containerId));
            if (!selected.length) return null;
            if (selected.length > 900) return {tooLarge:true};
            const index = new Map(selected.map((e,i) => [e.id,i]));
            const stamp = JSON.stringify(selected.map(e => [e.id,signature(e)]));
            // Dense diagrams can contain hundreds of primitives. Keep the full
            // selection for comparison and rendering, but collapse the local
            // icon strokes into their owning cards in the model's context.
            const generatedGroup = e => (e.groupIds || []).find(g =>
                /^[0-9a-f-]{36}(cardn[0-9]+|panel[012]|heading)$/i.test(g));
            const owners = new Map();
            for (const e of selected) {
                const group = generatedGroup(e);
                if (!group || e.type !== "rectangle") continue;
                const old = owners.get(group);
                if (!old || old.width*old.height < e.width*e.height) owners.set(group,e);
            }
            const records = [];
            for (const e of selected) {
                const group = generatedGroup(e), owner = owners.get(group);
                if (owner && owner !== e && !e.text && !e.boundElements?.length &&
                    ["rectangle","line","ellipse"].includes(e.type)) continue;
                records.push({
                    id:index.get(e.id), type:e.type, text:e.text, stroke:e.strokeColor, fill:e.backgroundColor,
                    x:Math.round(e.x), y:Math.round(e.y), width:Math.round(e.width), height:Math.round(e.height),
                    container:index.get(e.containerId || (owner !== e ? owner?.id : undefined)),
                    from:index.get(e.startBinding?.elementId), to:index.get(e.endBinding?.elementId)
                });
            }
            const context = JSON.stringify(records);
            const structured = selected.every(e => typeof e.customData?.excalidrawZDirector === "string");
            if ((!structured && context.length > 32000) || stamp.length > 1300000) return {tooLarge:true};
            const groups = new Set(selected.flatMap(e => e.groupIds || []));
            const attached = e => [e.containerId,e.frameId,e.startBinding?.elementId,e.endBinding?.elementId,
                ...(e.boundElements || []).map(x => x.id)].filter(Boolean);
            const canReplace = !selected.some(e => e.locked || e.type === "frame" || e.type === "embeddable") &&
                !all.some(e => attached(e).some(id => index.has(id) !== index.has(e.id)) ||
                   (!index.has(e.id) && (e.groupIds || []).some(g => groups.has(g))));
            const hasImage = selected.some(e => e.type === "image");
            const labels = selected.filter(e => e.text).map(e => e.text.trim()).filter(Boolean);
            const count = selected.filter(e => !e.containerId).length || selected.length;
            const files = {};
            if (hasImage) {
                const available = h._api.getFiles();
                for (const e of selected) if (e.type === "image" && e.fileId && available[e.fileId])
                    files[e.fileId] = available[e.fileId];
            }
            let png = "";
            try {
                const extent = (axis,size) => Math.max(...selected.map(e=>e[axis]+Math.abs(e[size] || 0))) -
                    Math.min(...selected.map(e=>e[axis]));
                const scale = Math.min(1.5,1900/Math.max(extent("x","width"),extent("y","height"),1));
                const result = await h.exportElementsToBlob(selected,files,{
                    viewBackgroundColor:"#ffffff",withBackground:true,exportEmbedScene:false,exportScale:scale
                });
                if (result.blobData.length < 18000000) png = result.blobData;
            } catch (_) { /* textual selection can still be useful */ }
            return {ids:[...ids],count,context,stamp,png,canReplace,hasImage,
                summary:labels.slice(0,3).join(" · ").slice(0,64)};
            """,arguments:["target":fileID],contentWorld:.page)
        try Task.checkCancellation()
        try await ensureReadable()
        guard let data = raw as? [String:Any] else {
            throw CodexIssue.problem("请先在画布上框选需要参考的图形。")
        }
        guard var context = data["context"] as? String,
              let ids = data["ids"] as? [String], let stamp = data["stamp"] as? String,
              let count = data["count"] as? Int else {
            throw CodexIssue.problem("选区过大，请减少所选图形或文字。")
        }
        let encoded = data["png"] as? String ?? ""
        let pixels = encoded.isEmpty ? nil : Data(base64Encoded:encoded)
        let containsImage = data["hasImage"] as? Bool == true
        if containsImage && pixels == nil {
            throw CodexIssue.problem("无法预览这个图片选区。请缩小选区，或从输入框直接添加图片。")
        }
        let canReplace = data["canReplace"] as? Bool == true
        var recovered: CodexExplainer.Recovery?
        if canReplace && !containsImage && stamp.contains("excalidrawZDirector") {
            recovered = try? await CodexExplainer.recover(stamp)
            try Task.checkCancellation()
            try await ensureReadable()
        }
        // Dense boards can exceed the reference budget just from repeating
        // geometry for captions. Preserve the limit and send only the visible
        // semantic graph in that case, never native IDs or structural tags.
        if context.utf8.count > 32_000, let recovered {
            let data = try JSONEncoder().encode(recovered.graph)
            if var compact = try JSONSerialization.jsonObject(with:data) as? [String:Any] {
                compact.removeValue(forKey:"message")
                context = String(decoding:try JSONSerialization.data(withJSONObject:compact),as:UTF8.self)
            }
        }
        guard context.utf8.count <= 32_000 else {
            throw CodexIssue.problem("选区过大，请减少所选图形或文字。")
        }
        return Selection(fileID:fileID,ids:ids,count:count,summary:data["summary"] as? String ?? "",
                         context:context,stamp:stamp,thumbnail:pixels.flatMap(NSImage.init(data:)),
                         pixels:pixels,includesImage:containsImage,canReplace:canReplace,director:recovered)
    }

    var readyForHistory: Bool { (try? editor()) != nil }

    /// Read only the previously inserted IDs, only on an explicit update.
    /// The normal transaction checks the full stamp again at mutation time.
    func verifiedStamp(_ saved: CodexHistoryTurn.Placement) async throws -> String {
        try await ensureReadable()
        let core = try editor()
        let result = try await core.webView.callAsyncJavaScript(Self.signatureCode + """
            const h = window.excalidrawZHelper;
            if (h.currentFileId !== target || !h._api) return null;
            const byID = new Map(h.getElements().map(e => [e.id,e]));
            if (ids.some(id => !byID.has(id))) return null;
            return JSON.stringify(ids.map(id => [id,signature(byID.get(id))]));
            """,arguments:["target":fileID,"ids":saved.ids],contentWorld:.page)
        guard let stamp = result as? String, CodexHistoryTurn.Placement(stamp:stamp,roles:saved.roles) == saved else {
            throw CodexIssue.problem("画布上的原图已变动。请重新引用当前图形，或将这一版新增到画布。")
        }
        try await ensureReadable()
        return stamp
    }

    func reveal(_ stamp:String) async throws {
        let core = try editor()
        let result = try await core.webView.callAsyncJavaScript("""
            const h = window.excalidrawZHelper;
            if (h.currentFileId !== target) return false;
            const wanted = new Set(JSON.parse(stamp).map(e => e[0]));
            const ids = h.getElements().filter(e => wanted.has(e.id)).map(e => e.id);
            if (!ids.length) return false;
            h.setSelectedElementIds(ids);
            h.zoomToFitElements(ids,{animate:true,maxZoom:1.3,viewportZoomFactor:0.8});
            return true;
            """,arguments:["target":fileID,"stamp":stamp],contentWorld:.page)
        guard result as? Bool == true else { throw CodexIssue.problem("这组图形已被撤销、删除或替换。") }
    }

    /// Routing, Core Text measurement and serialization can be expensive for
    /// dense diagrams. Send a single string to WebKit instead of bridging
    /// hundreds of nested dictionaries on the main actor.
    private nonisolated static func shapeJSON(
        _ draft: CodexDiagram, style: CodexStyle, palette: CodexPalette
    ) async throws -> String {
        try Task.checkCancellation()
        let shapes = draft.skeletons(style: style, palette: palette)
        let data = try JSONSerialization.data(withJSONObject: shapes, options: [.withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    func preview(_ draft: CodexDiagram, style: CodexStyle = .auto, palette: CodexPalette = .studio) async throws -> Preview {
        let shapes = try await Self.shapeJSON(draft, style: style, palette: palette)
        return try await render(shapeJSON:shapes, dense:(style == .auto ? draft.layout ?? .flow : style).isTriptych,
                                scale:min(1.5, 6.0 / sqrt(Double(max(draft.nodes.count,1)))))
    }

    func explainerPreview(_ draft: CodexDiagram, palette: CodexPalette) async throws -> Preview {
        let scene = try await CodexExplainer.render(draft,palette:palette)
        return try await render(prepared:scene,dense:false,scale:1.5)
    }

    func preview(_ chart: CodexMermaid) async throws -> Preview {
        try await render(definition:chart.definition(), dense:false, scale:1.5)
    }

    private func render(shapeJSON:String = "", definition:String = "", prepared:CodexExplainer.Scene? = nil, dense:Bool, scale:Double) async throws -> Preview {
        try Task.checkCancellation()
        let core = try editor()
        let data = try await core.webView.callAsyncJavaScript("""
            const h = window.excalidrawZHelper;
            if (h.currentFileId !== target) return null;
            let elements, exportScale = scale;
            if (nativeJSON) {
                elements = JSON.parse(nativeJSON);
                if (!Array.isArray(elements) || !elements.length || elements.length > 512 ||
                    elements.some(e => !["rectangle","diamond","ellipse","text","line","arrow"].includes(e.type)
                        || e.link || e.fileId || e.isDeleted ||
                        ![e.x,e.y,e.width,e.height].every(v => Number.isFinite(v) && Math.abs(v)<50000))) return "plan";
                const extent = (key,size) => Math.max(...elements.map(e => e[key]+e[size])) -
                    Math.min(...elements.map(e => e[key]));
                exportScale = Math.min(scale,3600/Math.max(1,extent("x","width"),extent("y","height")));
            } else if (definition) {
                let converted;
                try {
                    converted = await h.mermaidToElements(definition, {
                        regenerateIds:true,
                        mermaidConfig:{securityLevel:"strict", maxEdges:72, maxTextSize:8000,
                            suppressErrorRendering:true, flowchart:{curve:"linear",nodeSpacing:50,rankSpacing:70}}
                    });
                } catch (_) { return "syntax"; }
                if (h.currentFileId !== target) return null;
                elements = converted.elements;
                if (Object.keys(converted.files || {}).length || !elements.length ||
                    elements.some(e => !["rectangle","diamond","ellipse","arrow","text","line"].includes(e.type)
                        || e.link || e.fileId || e.isDeleted ||
                        ![e.x,e.y,e.width,e.height].every(v => Number.isFinite(v) && Math.abs(v)<50000))) return "invalid";
                const shapes = elements.filter(e => e.type !== "text" && e.type !== "arrow" && e.type !== "line");
                const arrows = elements.filter(e => e.type === "arrow" || e.type === "line");
                if (!shapes.length || shapes.length > 48 || arrows.length > 72 || elements.length > 240) return "size";
                for (const e of elements) {
                    if (e.groupIds) e.groupIds = e.groupIds.map(id => prefix+id);
                    if (e.type === "text") {
                        for (const key of ["text","originalText"]) {
                            // The converter can wrap immediately before a literal break.
                            if (e[key]) e[key] = e[key].replace(/\\n*<br *\\/?>\\n*/gi,"\\n");
                        }
                    }
                }
                const span = (p,s) => Math.max(...elements.map(e => e[p]+Math.abs(e[s]))) -
                                      Math.min(...elements.map(e => e[p]));
                exportScale = Math.min(scale, 3600/Math.max(span("x","width"),span("y","height"),1));
            } else {
                const shapes = JSON.parse(shapeJSON);
                for (const shape of shapes) if (shape.groupIds)
                    shape.groupIds = shape.groupIds.map(id => prefix+id);
                elements = h.createElements(shapes, {regenerateIds:true});
            }
            if (!elements.length) return null;
            if (dense) {
                // The editor uses normalized path length for bound text. The
                // midpoint of a long return path may be a crossing with an
                // unrelated main path. Choose a clear segment after binding.
                const byId = new Map(elements.map(e => [e.id,e]));
                const lines = [], occupied = [];
                for (const a of elements.filter(e => e.type === "arrow")) {
                    for (let i=1, start=0; i<a.points.length; i++) {
                        const [x,y] = a.points[i-1], [u,v] = a.points[i];
                        const dx=u-x, dy=v-y, length=Math.hypot(dx,dy);
                        lines.push({id:a.id,x:a.x+x,y:a.y+y,dx,dy,length,start});
                        start+=length;
                    }
                }
                const intersects = (r,s) =>
                    r.x < s.x+s.w && r.x+r.w > s.x && r.y < s.y+s.h && r.y+r.h > s.y;
                for (const text of elements.filter(e => e.type === "text" && byId.get(e.containerId)?.type === "arrow")) {
                    const own = lines.filter(p => p.id === text.containerId);
                    const total = own.reduce((l,p) => l+p.length,0);
                    if (!total || own.length < 2) continue;
                    let best;
                    for (const p of own) {
                        const horizontal = Math.abs(p.dx)>Math.abs(p.dy);
                        const size = horizontal ? text.width : text.height;
                        if (p.length < size+16) continue;
                        for (const t of [0.5,0.35,0.65,0.2,0.8]) {
                            if (p.length*Math.min(t,1-t) < size/2+8) continue;
                            const cx=p.x+p.dx*t, cy=p.y+p.dy*t;
                            const r={x:cx-text.width/2-6,y:cy-text.height/2-5,w:text.width+12,h:text.height+10};
                            const hits = lines.filter(q => q.id !== text.containerId && intersects(r,{
                                x:q.x+Math.min(0,q.dx)-2, y:q.y+Math.min(0,q.dy)-2,
                                w:Math.abs(q.dx)+4,h:Math.abs(q.dy)+4
                            })).length;
                            const k = (p.start+p.length*t)/total;
                            const cost = 100*hits + (occupied.some(o => intersects(o,r)) ? 1000 : 0) +
                                         (horizontal ? 0 : 2) + Math.abs(0.5-t) + Math.abs(0.5-k);
                            if (!best || cost < best.cost) best={r,cx,cy,k,cost};
                        }
                    }
                    if (!best) continue;
                    text.labelPosition=best.k;
                    text.x=best.cx-text.width/2;
                    text.y=best.cy-text.height/2;
                    occupied.push(best.r);
                }
            }
            const exported = await h.exportElementsToBlob(elements, {}, {
              viewBackgroundColor:"#ffffff", withBackground:true, exportScale
            });
            return { png:exported.blobData, elements:JSON.stringify(elements) };
            """, arguments: ["target":fileID,"shapeJSON":shapeJSON,"prefix":UUID().uuidString,
                            "definition":definition,"nativeJSON":prepared?.elements ?? "","dense":dense,"scale":scale], contentWorld: .page)
        try Task.checkCancellation()
        _ = try editor()
        if let problem = data as? String {
            if problem == "plan" { throw CodexIssue.problem("讲解图的图元无效，请检查图稿。画布未更改。") }
            throw CodexIssue.problem(problem == "size" ? "请将图分成每张最多 48 个节点、72 条连线。" :
                "无法将 Mermaid 转成可编辑图形。请检查流程图语法，或重新生成。画布未更改。")
        }
        guard let result = data as? [String:String], let encoded = result["png"],
              let bytes = Data(base64Encoded: encoded), let image = NSImage(data: bytes),
              let elements = result["elements"] else {
            throw CodexIssue.problem("预览生成失败，画布未更改。请重新生成。")
        }
        return Preview(image:image,elements:elements,checks:prepared?.warnings ?? [],roles:prepared?.roles ?? [:])
    }

    /// The JS transaction is synchronous so a document change cannot interleave
    /// with checking IDs and applying the edit. One update = one undo step.
    func apply(_ preview: Preview, replacing previous: String?, reuse: [String:String] = [:]) async throws -> String {
        let core = try editor()
        let response = try await core.webView.callAsyncJavaScript(Self.transaction,
            arguments: ["target":fileID, "batch":preview.elements, "prior":previous ?? "[]",
                        "reuseIDs":reuse], contentWorld:.page)
        guard let stamp = response as? String, !stamp.isEmpty else {
            throw CodexIssue.problem("原图已更改、撤销或关联到其他图形。为保留你的编辑，请重新引用或选择新增。")
        }
        if core.documentSyncController.currentLoadedFileID == fileID {
            core.documentSyncController.scheduleProgrammaticMutationCommit(reason:"codexDiagram")
        }
        return stamp
    }

    private static let signatureCode = #"""
    // Excalidraw assigns new version nonces on undo/redo. Compare the actual
    // geometry, content, appearance and bindings instead of the revision ID.
    const signature = e => {
        const {version,versionNonce,updated,index,...fields} = e;
        fields.boundElements = [...(fields.boundElements || [])].sort((a,b) => a.id.localeCompare(b.id));
        if (e.type === "arrow") fields.moveMidPointsWithElement ??= false;
        return fields;
    };
    """# + "\n"

    static let transaction = signatureCode + #"""
    const h = window.excalidrawZHelper;
    if (h.currentFileId !== target || !h._api) return null;
    const created = JSON.parse(batch), stamps = new Map(JSON.parse(prior));
    const all = h.getElementsIncludingDeleted();
    const live = all.filter(e => !e.isDeleted);
    const old = live.filter(e => stamps.has(e.id));
    const equal = (a,b,epsilon = 0.00001) => {
        if (a === b) return true;
        if (typeof a === "number" && typeof b === "number") return Math.abs(a-b) <= epsilon;
        if (!a || !b || typeof a !== "object" || typeof b !== "object") return false;
        return Object.keys(a).length === Object.keys(b).length &&
            Object.keys(a).every(k => equal(a[k],b[k],epsilon));
    };
    const remap = new Map(Object.entries(reuseIDs));
    const reused = new Set(remap.values());
    const unchanged = e => {
        // Stamps cross a JSON boundary. WebKit can add optional properties
        // with value undefined when rebuilding a shape on redo.
        const a = JSON.parse(JSON.stringify(signature(e))), b = stamps.get(e.id);
        // A redo measures bound text with the installed font instead of
        // the conservative preview width. Its center, text, height, font,
        // bindings and styling must still match. Free text stays exact.
        if (reused.has(e.id) && a.type === "text" && a.containerId && a.autoResize &&
            a.textAlign === "center" && b.textAlign === "center") {
            const tolerance = stamps.get(a.containerId)?.type === "arrow" ? 1.001 : 0.001;
            if (!equal(a.x + a.width/2,b.x + b.width/2,tolerance) || !equal(a.y,b.y,tolerance)) return false;
            for (const k of ["x","y","width"]) { delete a[k]; delete b[k]; }
        }
        // Redo normalizes bound arrow endpoints to the editor's 6px gap,
        // shifting each end by up to half a pixel. Other edits stay guarded.
        if (a.type === "arrow" && a.startBinding && a.endBinding) {
            for (const k of ["x","y","width","height","points"]) {
                if (!equal(a[k],b[k],1.001)) return false;
                delete a[k]; delete b[k];
            }
            for (const k of ["startBinding","endBinding"]) {
                if (!equal(a[k],b[k],0.005)) return false;
                delete a[k]; delete b[k];
            }
        }
        return equal(a,b);
    };
    if (!created.length || old.length !== stamps.size ||
        old.some(e => e.locked || !unchanged(e))) return null;
    const refs = e => [e.containerId, e.frameId, e.startBinding?.elementId, e.endBinding?.elementId,
        ...(e.boundElements || []).map(b => b.id)].filter(Boolean);
    if (live.some(e => refs(e).some(id => stamps.has(e.id) !== stamps.has(id)))) return null;
    const previousGroups = new Set(old.flatMap(e => e.groupIds || []));
    if (live.some(e => !stamps.has(e.id) && (e.groupIds || []).some(id => previousGroups.has(id)))) return null;
    const used = new Set(all.map(e => e.id));
    if (created.some(e => used.has(e.id))) return null;
    const left = items => items.reduce((v,e) => Math.min(v,e.x),Infinity);
    const top = items => items.reduce((v,e) => Math.min(v,e.y),Infinity);
    const right = items => items.reduce((v,e) => Math.max(v,e.x + Math.max(e.width,0)), -Infinity);
    const bottom = items => items.reduce((v,e) => Math.max(v,e.y + Math.max(e.height,0)), -Infinity);
    let x = old.length ? left(old) : live.length ? right(live) + 112 : 0;
    const y = old.length ? top(old) : live.length ? top(live) : 0;
    if (old.length) {
        // A wider revision can otherwise cover a note placed beside the first draft.
        const endX = x + right(created) - left(created);
        const endY = y + bottom(created) - top(created);
        const neighbors = live.filter(e => !stamps.has(e.id));
        if (neighbors.some(e => e.x < endX && e.x + e.width > x && e.y < endY && e.y + e.height > y)) {
            x = right(neighbors) + 112;
        }
    }
    const dx = x - left(created), dy = y - top(created);
    const original = new Map(old.map(e => [e.id,e]));
    const wanted = new Map(created.map(e => [e.id,e]));
    if (reused.size !== remap.size || [...remap].some(([key,id]) =>
        !wanted.has(key) || !original.has(id) || wanted.get(key).type !== original.get(id).type)) return null;
    // Remap both ends of every reference in a single transaction. Assigning
    // a fresh version lets Excalidraw undo a revision without cloning nodes.
    const resolve = id => remap.get(id) || id;
    const placed = created.map(e => {
        const item = {...e, id:resolve(e.id), x:e.x+dx, y:e.y+dy, index:null};
        if (!remap.size) return item;
        const before = original.get(item.id);
        if (before) {
            item.seed = before.seed;
            item.version = before.version+1;
            item.versionNonce = Math.floor(Math.random()*2147483647);
            item.updated = Date.now();
        }
        if (item.containerId) item.containerId = resolve(item.containerId);
        if (item.boundElements) item.boundElements = item.boundElements.map(b => ({...b,id:resolve(b.id)}));
        for (const key of ["startBinding","endBinding"]) {
            const binding = item[key];
            if (binding) item[key] = {...binding,elementId:resolve(binding.elementId)};
        }
        return item;
    });
    if (old.length) {
        const kept = all.filter(e => !reused.has(e.id)).map(e => stamps.has(e.id)
            ? {...e, isDeleted:true, version:e.version+1, versionNonce:Math.floor(Math.random()*2147483647), updated:Date.now()}
            : e);
        h._api.updateScene({elements:[...kept,...placed],captureUpdate:"IMMEDIATELY"});
    } else {
        h.addElements(placed,{captureUpdate:"IMMEDIATELY"});
    }
    const ids = new Set(placed.map(e => e.id));
    const result = h.getElements().filter(e => ids.has(e.id));
    try {
        h.setSelectedElementIds([...ids]);
        h.zoomToFitElements([...ids],{animate:false, maxZoom:1, viewportZoomFactor:0.82});
    } catch (_) { /* the camera is independent of the completed edit */ }
    return JSON.stringify(result.map(e => [e.id,signature(e)]));
    """#
}
#endif
