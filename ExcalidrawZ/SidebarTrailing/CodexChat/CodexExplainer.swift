#if os(macOS) && CODEX_DESKTOP
import Foundation
import JavaScriptCore

/// A composition policy, separate from CodexStyle's existing layout recipes.
/// The renderer and contract are the same files shipped with the portable skill.
enum CodexExplainer {
    static let layouts: [CodexStyle] = [.flow,.swimlane,.experiment,.architecture,.timeline]

    static func title(_ style: CodexStyle?) -> String {
        switch style {
        case .flow: "机制与反馈"
        case .swimlane: "路径对照"
        case .experiment: "诊断矩阵"
        case .architecture: "分层架构"
        case .timeline: "耗时对比"
        default: "技术讲解"
        }
    }

    static func examplePrompt(_ style: CodexStyle) -> String {
        switch style {
        case .flow: "解释新对话如何使用个人偏好。上次用户确认以后按周汇总，系统写入偏好。本次用户问本月订单，系统读取偏好，组装上下文，生成按周汇总的答复。请分开标出写入和读取。"
        case .swimlane: "并排对照同一张订单流程图的两种导入方式。粘贴截图得到整张位图，只能整体缩放。导入已绑定的原生节点和连线，能单独改字，移动框时连线也跟随。"
        case .experiment: "用诊断矩阵列出绘图排查问题。只见源码时检查原文模式，切换到空白绘图验证。转换失败时检查代码块完整性，单独预览一张流程图。不能替换时检查选区的外部连线，保留原选区并在旁边新增。"
        case .architecture: "按入口、服务和存储三层画图。读者网页和馆员工作台共用检索服务，只有馆员工作台能登记入库。检索查阅书目索引，入库写入库存记录。不补未提及的依赖。"
        case .timeline: "用同一尺度比较两项独立查询的总等待时间。教学假设为 3 s 和 4 s，忽略额外开销。依次查询总计 7 s，同时发起总计 4 s。标明口径。"
        default: ""
        }
    }

    // The command-line tests are run at the checkout root. The application
    // always uses its own immutable signed resources, never the working directory.
    private static func resource(_ relative: String) throws -> Data {
        #if CODEX_RUNTIME_TEST
        let base = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
            .appendingPathComponent("CodexBuild/Skills/excalidraw-explainer",isDirectory:true)
        #else
        guard let base = Bundle.main.resourceURL?.appendingPathComponent("Explainer",isDirectory:true)
        else { throw CodexIssue.problem("未找到技术讲解资源。") }
        #endif
        do { return try Data(contentsOf:base.appendingPathComponent(relative)) }
        catch { throw CodexIssue.problem("技术讲解资源不完整，请检查安装包。") }
    }

    static func rules() throws -> String {
        String(decoding:try resource("references/contract.md"),as:UTF8.self)
    }

    static func example(_ style: CodexStyle) throws -> CodexDiagram {
        guard layouts.contains(style) else { throw CodexIssue.problem("未找到对应的讲解示例。") }
        return try CodexDiagram.decode(resource("assets/" + style.rawValue + ".json"))
    }

    struct Scene: Sendable {
        let elements: String
        let warnings: [String]
        let roles: [String:String]
    }

    /// No native bindings are exported to JS. Only the bundled program is
    /// compiled. Plan JSON, palette and fresh identifiers are data arguments.
    private nonisolated static func run(_ function: String, arguments: [String]) throws -> Data {
        try Task.checkCancellation()
        let program = String(decoding:try resource("scripts/board.js"),as:UTF8.self)
        guard let context = JSContext() else { throw CodexIssue.problem("无法启动本地排版引擎。") }
        context.evaluateScript(program)
        guard context.exception == nil, let fn = context.objectForKeyedSubscript(function),
              !fn.isUndefined else { throw CodexIssue.problem("无法载入技术讲解排版规则。") }
        let result = fn.call(withArguments:arguments)
        if let failure = context.exception {
            let reason = failure.forProperty("message")?.toString() ?? "请检查讲解图稿。"
            throw CodexIssue.problem(String(reason.prefix(220)) + " 画布未更改。")
        }
        try Task.checkCancellation()
        guard let raw = result?.toString(), raw.utf8.count <= 2_000_000 else {
            throw CodexIssue.problem("图稿过大或无法读取。")
        }
        return Data(raw.utf8)
    }

    struct Recovery: Sendable {
        let graph: CodexDiagram
        let roles: [String:String]
        let palette: CodexPalette
    }

    nonisolated static func recover(_ stamp: String) async throws -> Recovery {
        struct Recovered: Decodable {
            let plan: CodexDirector.Plan
            let roles: [String:String]
            let palette: String
        }
        guard stamp.utf8.count <= 1_300_000 else { throw CodexIssue.problem("选区过大。") }
        let data = try run("restoreDirectorJSON",arguments:[stamp])
        let source = try JSONDecoder().decode(Recovered.self,from:data)
        let graph = try CodexDirector.compose(source.plan)
        guard graph.director != nil, let palette = CodexPalette(rawValue:source.palette),
              Set(source.roles.values).count == source.roles.count, !source.roles.isEmpty else {
            throw CodexIssue.problem("请选择一张完整的导演图。")
        }
        return Recovery(graph:graph,roles:source.roles,palette:palette)
    }

    nonisolated static func render(_ draft: CodexDiagram, palette: CodexPalette) async throws -> Scene {
        let plan = String(decoding:try JSONEncoder().encode(draft),as:UTF8.self)
        var arguments = [plan,palette.rawValue,UUID().uuidString]
        if let focus = draft.director?.focus { arguments.append(focus) }
        let raw = try run("renderExplainerJSON",arguments:arguments)
        guard let scene = try JSONSerialization.jsonObject(with:raw) as? [String:Any],
              let elements = scene["elements"] as? [[String:Any]], !elements.isEmpty,
              elements.count <= 512, let checks = scene["warnings"] as? [String],
              let roles = scene["roles"] as? [String:String]
        else { throw CodexIssue.problem("未能生成有效的技术讲解预览。") }
        let data = try JSONSerialization.data(withJSONObject:elements)
        return Scene(elements:String(decoding:data,as:UTF8.self),warnings:checks,roles:roles)
    }
}
#endif
