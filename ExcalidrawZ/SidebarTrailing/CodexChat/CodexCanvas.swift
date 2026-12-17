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
              !core.webView.isLoading else {
            throw CodexIssue.problem("画布尚未就绪或文件已切换，请在当前文件中重试。")
        }
        if case .collaborationFile = active {
            throw CodexIssue.problem("请在本地文件中使用 Codex 绘图。")
        }
        return core
    }

    func selection() async throws -> String {
        let active = fileState.currentActiveFile
        guard AIChatPreferences.shared.allowsFileAccess(for: active),
              await LockedContentAIGuard.canAIRead(activeFile: active),
              AIChatPreferences.shared.allowsFileAccess(for: fileState.currentActiveFile) else {
            throw CodexIssue.problem("此文件受保护或已关闭 AI 访问，无法附加选区。")
        }
        let core = try editor()
        let content = try await core.webView.callAsyncJavaScript("""
            const h = window.excalidrawZHelper;
            if (h.currentFileId !== target) return null;
            const ids = new Set(h.getSelectedElementIds());
            const selected = h.getElements().filter(e => ids.has(e.id) || ids.has(e.containerId));
            if (selected.length === 0) return null;
            if (selected.length > 80) return "";
            const index = new Map(selected.map((e,i) => [e.id,i]));
            return JSON.stringify(selected.map(e => ({
              id: index.get(e.id), type: e.type, text: e.text,
              x: Math.round(e.x), y: Math.round(e.y), width: Math.round(e.width), height: Math.round(e.height),
              container: index.get(e.containerId), from: index.get(e.startBinding?.elementId),
              to: index.get(e.endBinding?.elementId), color: e.backgroundColor
            })));
            """, arguments: ["target":fileID], contentWorld: .page)
        _ = try editor()
        guard let value = content as? String else {
            throw CodexIssue.problem("请先在画布上选中需要参考的图形。")
        }
        guard !value.isEmpty, value.utf8.count <= 16_000 else {
            throw CodexIssue.problem("选区过大，请减少所选图形或文字。")
        }
        return value
    }

    func preview(_ draft: CodexDiagram) async throws -> Preview {
        let core = try editor()
        let data = try await core.webView.callAsyncJavaScript("""
            const h = window.excalidrawZHelper;
            if (h.currentFileId !== target) return null;
            const elements = h.createElements(shapes, {regenerateIds:true});
            if (!elements.length) return null;
            const exported = await h.exportElementsToBlob(elements, {}, {
              viewBackgroundColor:"#ffffff", withBackground:true, exportScale:scale
            });
            return { png:exported.blobData, elements:JSON.stringify(elements) };
            """, arguments: ["target":fileID,"shapes":draft.skeletons(),
                            "scale":min(1.5, 6.0 / sqrt(Double(max(draft.nodes.count,1))))], contentWorld: .page)
        _ = try editor()
        guard let result = data as? [String:String], let encoded = result["png"],
              let bytes = Data(base64Encoded: encoded), let image = NSImage(data: bytes),
              let elements = result["elements"] else {
            throw CodexIssue.problem("预览生成失败，画布未更改。请重新生成。")
        }
        return Preview(image: image, elements: elements)
    }

    /// The JS transaction is synchronous so a document change cannot interleave
    /// with checking IDs and applying the edit. One update = one undo step.
    func apply(_ preview: Preview, replacing previous: String?) async throws -> String {
        let core = try editor()
        let response = try await core.webView.callAsyncJavaScript(Self.transaction,
            arguments: ["target":fileID, "batch":preview.elements, "prior":previous ?? "[]"], contentWorld:.page)
        guard let stamp = response as? String, !stamp.isEmpty else {
            throw CodexIssue.problem("上一版已被修改、撤销或关联到其他图形。为保留你的编辑，请选择新增。")
        }
        if core.documentSyncController.currentLoadedFileID == fileID {
            core.documentSyncController.scheduleProgrammaticMutationCommit(reason:"codexDiagram")
        }
        return stamp
    }

    static let transaction = #"""
    const h = window.excalidrawZHelper;
    if (h.currentFileId !== target || !h._api) return null;
    const created = JSON.parse(batch), stamps = new Map(JSON.parse(prior));
    const all = h.getElementsIncludingDeleted();
    const live = all.filter(e => !e.isDeleted);
    const old = live.filter(e => stamps.has(e.id));
    // Excalidraw assigns new version nonces on undo/redo. Compare the actual
    // geometry, content, appearance and bindings instead of the revision ID.
    const signature = e => {
        const {version,versionNonce,updated,index,...fields} = e;
        fields.boundElements = [...(fields.boundElements || [])].sort((a,b) => a.id.localeCompare(b.id));
        if (e.type === "arrow") fields.moveMidPointsWithElement ??= false;
        return fields;
    };
    const equal = (a,b,epsilon = 0.00001) => {
        if (a === b) return true;
        if (typeof a === "number" && typeof b === "number") return Math.abs(a-b) <= epsilon;
        if (!a || !b || typeof a !== "object" || typeof b !== "object") return false;
        return Object.keys(a).length === Object.keys(b).length &&
            Object.keys(a).every(k => equal(a[k],b[k],epsilon));
    };
    const unchanged = e => {
        const a = signature(e), b = stamps.get(e.id);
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
    const placed = created.map(e => ({...e, x:e.x+dx, y:e.y+dy, index:null}));
    if (old.length) {
        const kept = all.map(e => stamps.has(e.id)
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
