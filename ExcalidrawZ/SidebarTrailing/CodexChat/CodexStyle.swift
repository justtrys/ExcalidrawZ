#if os(macOS) && CODEX_DESKTOP
import Foundation

/// Each recipe includes a semantic layout, a visual treatment, a prompt users
/// can edit, and an example rendered with the exact same canvas pipeline.
enum CodexStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto, flow, architecture, mind, swimlane, timeline, sketch

    var id: String { rawValue }
    static var recipes: [Self] { allCases.filter { $0 != .auto } }

    var title: String {
        switch self {
        case .auto: "自动风格"
        case .flow: "轻盈流程"
        case .architecture: "分层架构"
        case .mind: "发散导图"
        case .swimlane: "协作泳道"
        case .timeline: "里程碑"
        case .sketch: "手绘便签"
        }
    }
    var symbol: String {
        switch self {
        case .auto: "wand.and.stars"
        case .flow: "arrow.triangle.branch"
        case .architecture: "square.3.layers.3d"
        case .mind: "point.3.connected.trianglepath.dotted"
        case .swimlane: "rectangle.split.3x1"
        case .timeline: "calendar"
        case .sketch: "note.text"
        }
    }
    var summary: String {
        switch self {
        case .auto: "由 Codex 根据内容选择布局"
        case .flow: "突出主路径，把异常分支放在下方"
        case .architecture: "用分区区分不同层级，标出关键依赖"
        case .mind: "从中心主题向两侧展开，同一分支使用同一颜色"
        case .swimlane: "每行一个角色，按时间从左到右展示交接"
        case .timeline: "将阶段、时间和交付物串成一条路线"
        case .sketch: "便签、手绘线条和暖色纸面，适合创意讨论"
        }
    }
    var example: String {
        switch self {
        case .auto: "帮我把以下内容整理成一张清晰、可编辑的图。"
        case .flow: "画一张从下单到签收的订单流程图。主路径从左到右，支付成功后发货，失败时提醒重试，逾期未支付就关闭订单。用菱形表示判断，清楚标出两条分支。"
        case .architecture: "画一张知识库问答的系统架构图。按用户入口、接入层、检索与生成、数据层分区，展示网页端、网关、向量检索、模型、向量库和文档库的依赖，用短语标注关键调用。"
        case .mind: "以「新产品发布」为中心画双向思维导图。按用户洞察、产品准备、渠道推广、数据复盘分出四支，每支用两个可执行的短语展开。"
        case .swimlane: "画一个退款审批泳道图，按顾客、客服、财务分三行。从提交申请到原路退款，标出资料不全时的补交流程和各角色的交接。"
        case .timeline: "画一张产品迭代路线图。按第 1 周调研、第 2 周原型、第 3 周内测、第 4 周发布排列，每个阶段只写一个关键交付物。"
        case .sketch: "把「让第一次使用更顺畅」做成一块手绘便签板。从入口、引导、反馈三个方向各列两条具体改善建议。不要用箭头连接并列的想法。"
        }
    }
    var instructions: String {
        let layout = """
        Choose layout: flow for processes, architecture for dependency layers, mind for branching
        concepts, swimlane for responsibility handoffs, timeline for chronological milestones,
        sketch for idea boards. For flow: a horizontal spine, decision alternatives below the
        appropriate decision, join only when meaningful. For architecture: a column per layer
        from entry to services to data. groups lists concise column names in order. Parallel
        services use different rows. For swimlane: a row per actor, groups lists row names,
        consecutive steps move right. For mind: root FIRST, directed edges from parent to child,
        3-6 main branches with short leaves, no redundant edges. For timeline: chronological array
        order, consecutive directed links, short phase label, detail contains the date or outcome.
        For sketch: 2-3 columns of independent notes, use detail to show specifics, no links unless
        asked. Always keep the user's actual relationships. groups is [] except for named layers
        and swimlanes. Keep rows/columns contiguous and avoid more than 6 columns by default.
        """
        return layout + (self == .auto ? "\nChoose the layout that best explains the request."
            : "\nSelected style: \(rawValue). For any diagram, set layout to \(rawValue) and follow its composition.")
    }
}
#endif
