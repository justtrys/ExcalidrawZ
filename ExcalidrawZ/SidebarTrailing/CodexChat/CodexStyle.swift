#if os(macOS) && CODEX_DESKTOP
import Foundation

/// Prompt policy is separate from layout. Neither blank option is a layout
/// that can be returned by the model or used to re-style an existing graph.
enum CodexTemplate: Hashable, Identifiable, Sendable {
    case blank
    case drawing
    case director
    case explainer
    case styled(CodexStyle)

    init(saved: String?) {
        switch saved {
        case nil, "director": self = .director
        case "blank": self = .blank
        case "drawing": self = .drawing
        case "explainer": self = .explainer
        default: self = .styled(CodexStyle(rawValue: saved ?? "") ?? .auto)
        }
    }

    var id: String {
        switch self {
        case .director: "director"
        case .blank: "blank"
        case .drawing: "drawing"
        case .explainer: "explainer"
        case .styled(let style): style.rawValue
        }
    }
    var style: CodexStyle {
        if case .styled(let style) = self { return style }
        return .auto
    }
    var isBlank: Bool {
        self == .blank || self == .drawing
    }
    var title: String {
        switch self {
        case .director: "AI 绘图导演"
        case .blank: "空白模板"
        case .drawing: "空白绘图"
        case .explainer: "技术讲解"
        case .styled(let style): style.title
        }
    }
    var symbol: String {
        switch self {
        case .director: "movieclapper"
        case .blank: "doc"
        case .drawing: "pencil.and.outline"
        case .explainer: "rectangle.on.rectangle.angled"
        case .styled(let style): style.symbol
        }
    }
    var summary: String {
        switch self {
        case .director: "说清楚想让谁看懂什么。AI 提炼主线、安排构图、突出重点，再和你一起改同一张图。"
        case .blank: "只发原文和你附加的资料，不加提示词、历史或绘图偏好。回复按原文显示。"
        case .drawing: "仅要求可编辑的绘图格式，不添加风格、历史或绘图偏好。"
        case .explainer: "围绕一个问题，按内容选用机制、对照、矩阵、架构或耗时图。支持本地预览图稿。"
        case .styled(let style): style.summary
        }
    }

    /// A pinned selection is explicit user data. Never add an instruction
    /// or even a separator when there is no selection.
    static func original(_ text: String, selection: String?) -> String {
        guard let selection, !selection.isEmpty else { return text }
        return text.isEmpty ? selection : text + "\n\n" + selection
    }

    func prompt(_ input: String, hasAttachments: Bool) -> String {
        if isBlank { return input }
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return hasAttachments ? "请按参考图重绘为可编辑的图形，保留文字、层级和连接关系。" :
            "请整理并美化引用的选区，保留原意和连接关系。"
    }
}

/// Each recipe includes a semantic layout, a visual treatment, a prompt users
/// can edit, and an example rendered with the exact same canvas pipeline.
enum CodexStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto, flow, architecture, mind, swimlane, timeline, sketch

    case paper, experiment, platform, dataflow

    var id: String { rawValue }
    static var triptychs: [Self] { [.paper,.experiment,.platform,.dataflow] }
    var isTriptych: Bool { Self.triptychs.contains(self) }
    static var essentials: [Self] { recipes.filter { !$0.isTriptych } }
    static var recipes: [Self] { allCases.filter { $0 != .auto } }

    var title: String {
        switch self {
        case .paper: "论文方法"
        case .experiment: "消融实验"
        case .platform: "企业架构"
        case .dataflow: "数据湖仓"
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
        case .paper: "book.pages"
        case .experiment: "slider.horizontal.3"
        case .platform: "server.rack"
        case .dataflow: "cylinder.split.1x2"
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
        case .auto: "根据内容自动选择布局"
        case .paper: "左侧输入，中间展开方法，右侧展示任务与验证"
        case .experiment: "每行只改变一个变量，标明对照、测量和解读方式"
        case .platform: "接入、服务与交付三段，区分业务调用与控制路径"
        case .dataflow: "按来源并排追踪采集、加工、治理与消费端"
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
        case .paper: "用一张论文方法图解释图文双塔检索。左侧按训练和推理列出配对图文、批内样本、图库和查询。中间分两步解释双塔编码与共享空间对齐，标出归一化、相似度矩阵和双向对比损失。右侧区分训练目标、负例、候选索引和 Top-K 检索。标出真正共享的特征，避免虚构实验分数。"
        case .experiment: "设计一张检索增强问答的消融实验图。左侧列出完整基线、去掉重排、去掉引用约束、缩小候选集四组。中间按行对齐受控操作与测量方法，固定语料、评测集和生成模型。右侧写各指标能检验的假设。区分检索质量、证据一致性与开销，不填虚构结果。"
        case .platform: "画一张企业智能体平台的技术架构图。左侧按业务请求、知识入库、工具调用、模型接入和运营策略划分入口。中间拆成服务编排与执行资源，写出鉴权、检索、授权、路由和审计接口。右侧列对应的业务交付物。标注知识与推理依赖，沿主路径从左向右，分清在线请求和后台控制。"
        case .dataflow: "画零售企业实时与离线一体的湖仓架构。左侧列订单库变更、埋点事件、商品主数据、仓储快照和质量规则。中间两列分别写采集方式与分层加工，保留 CDC、水位线、去重键、维表和质量隔离逻辑。右侧对应营收看板、行为漏斗、商品画像、库存预警和质量工单。给跨行依赖标上数据产物。"
        case .auto: "帮我把以下内容整理成一张清晰、可编辑的图。"
        case .flow: "画一张从下单到签收的订单流程图。主路径从左到右，支付成功后发货，失败时提醒重试，逾期未支付就关闭订单。用菱形表示判断，清楚标出两条分支。"
        case .architecture: "画一张知识库问答的系统架构图。按用户入口、接入层、检索与生成、数据层分区，展示网页端、网关、向量检索、模型、向量库和文档库的依赖，用短语标注关键调用。"
        case .mind: "以「新产品发布」为中心画双向思维导图。按用户洞察、产品准备、渠道推广、数据复盘分出四支，每支用两个可执行的短语展开。"
        case .swimlane: "画一个退款审批泳道图，按顾客、客服、财务分三行。从提交申请到原路退款，标出资料不全时的补交流程和各角色的交接。"
        case .timeline: "画一张产品迭代路线图。按第 1 周调研、第 2 周原型、第 3 周内测、第 4 周发布排列，每个阶段只写一个关键交付物。"
        case .sketch: "把「让第一次使用更顺畅」做成一块手绘便签板。从入口、引导、反馈三个方向各列两条具体改善建议。不要用箭头连接并列的想法。"
        }
    }
    struct Prompt: Identifiable {
        let title: String
        let content: String
        var id: String { title }
        init(_ title: String,_ content: String) { self.title = title; self.content = content }
    }

    /// Related briefs use the same layout. Only a deliberate send in chat
    /// can turn the edited prompt into a model request.
    var briefs: [Prompt] {
        switch self {
        case .paper:
            return [
                Prompt("图文双塔检索",example),
                Prompt("开放词汇检测","以开放词汇检测为主题画三段式论文方法图。左侧给出输入图像、文本短语、多尺度特征和候选区域。中间分两列解释视觉与语言的特征提取、跨模态融合、文本引导的查询选择和区域解码。右侧区分边界框、短语对齐、置信度与失败样本分析。标记视觉和文本在哪一步交换信息，不虚构检测分数。"),
                Prompt("检索增强生成","把检索增强生成画成一张论文总览图。左侧分别放入语料、问题、查询和候选段落。中间分两步写清文档索引、问题编码、向量召回及条件生成。右侧列出候选排序、生成答案、可追溯证据和核验过程。区分离线建库与在线回答，保留原材料中的数学符号和限制。")
            ]
        case .experiment:
            return [
                Prompt("问答系统消融",example),
                Prompt("跨模态鲁棒性","规划图文匹配模型的单因素鲁棒性实验。左侧放原始基线、只遮挡图像、只删除关键词、只改变描述措辞。中间对齐每组的受控扰动和评估方法，固定样本、编码器与候选库，记录召回率、排名变化与误匹配类型。右侧逐行给出要检验的问题。未提供实测数据时不填数值，不推断哪组更优。"),
                Prompt("推理开销拆解","画推理服务的效率实验设计。左侧为固定基线、仅关闭前缀缓存、仅调整批量、仅改变上下文长度。中间每行列受控条件及对应观测量，区分首字延迟、逐字延迟、吞吐和显存峰值。右侧写清可回答的性能问题和潜在混杂因素。保证硬件、模型、并发负载口径一致，不预填结论。")
            ]
        case .platform:
            return [
                Prompt("企业智能体平台",example),
                Prompt("多模型网关","画面向企业内部应用的多模型网关。左侧列聊天、批处理、向量化、运维和计费入口。中间把身份与预算校验、模型路由、流式响应、故障切换和用量采集拆成编排与执行两层。右侧给出调用结果、降级记录和成本报表。按 5 行对齐，标出策略控制与业务调用的不同方向，避免在故障切换时重复提交非幂等请求。"),
                Prompt("异地容灾切换","以主备两地的订单系统为例画三段式容灾设计。左侧按流量、订单数据、消息、配置和健康检查列出主站职责。中间对齐复制方式、备站资源、故障判定、写入隔离和人工确认。右侧说明切换后验证、对账、补偿与回切条件。标出异步复制的滞后风险，区分常态同步和故障时操作，不编造 RPO 或 RTO。")
            ]
        case .dataflow:
            return [
                Prompt("零售批流湖仓",example),
                Prompt("在线与离线特征","画机器学习特征平台的数据链路。左侧按历史交易、用户事件、商品主表、实体键和特征定义分行。中间分为加工注册与存储服务，标出事件时间、时间点一致的历史关联、物化更新和在线键值查询。右侧展示训练集、实时推理输入、特征发现与质量校验。分清训练和在线服务对同一份定义的依赖，避免未来信息泄漏。"),
                Prompt("工厂设备数据","画工业设备数据从车间到分析端的架构。左侧按传感器时序、设备告警、工单、质检记录和资产台账分行。中间写采集协议、断点补传、设备标识映射、事件时间分窗和异常隔离，标出资产台账如何关联各路数据。右侧对齐状态看板、故障定位、维护提醒、质量追溯与异常工单。仅使用材料中确认的设备和协议。")
            ]
        default: return []
        }
    }

    /// A reusable prompt mentions only the user's topic, never the gallery's example data.
    func prompt(for topic: String) -> String {
        let subject = topic.trimmingCharacters(in:.whitespacesAndNewlines)
        let source = subject.isEmpty ? "我引用的选区或上传的参考图" : "「\(subject)」"
        let request: String
        switch self {
        case .paper:
            request = "左侧按来源区分样本与先验，中间用两步展开核心方法及共享表示，右侧列出任务、输出和验证。用 (a)(b)(c) 分区，明确训练与推理的依赖，只写材料中出现的符号和结论。"
        case .experiment:
            request = "左侧列出基线和单因素变体，中间逐行对齐控制条件、操作与测量方法，右侧注明每个指标能支持的判断。把实验设计与实测结果分开，没有结果就只列待验证的问题。"
        case .platform:
            request = "左侧列出调用方、触发事件和权限边界，中间分两列展示编排服务及执行资源，右侧给出对应的业务产物与运行反馈。主调用从左向右，说明跨层协议或数据对象，分开在线业务与后台控制。"
        case .dataflow:
            request = "左侧按数据来源分行，中间对齐接入机制与加工层，标明主键、批流边界或质量检查，右侧列出可消费的数据产品和业务用途。给跨行依赖标出具体数据产物。"
        default: return example
        }
        return "请把\(source)整理为一张可编辑的三段式\(title)图。\n\(request)\n优先保留原文和真实依赖。资料充足时用 4–5 条并行路径，每个模块写短标题和一条具体说明，省去重复信息。"
    }

    var instructions: String {
        if isTriptych {
            let intent = switch self {
            case .paper: "Research method figure. Distinguish paired inputs, latent transformations and downstream tasks. Keep actual math notation. Separate training from inference. Never invent findings."
            case .experiment: "Ablation design. Each row is a baseline or one controlled change. Keep controls fixed. Distinguish interventions, measurements and interpretation. State hypotheses when results are missing."
            case .platform: "Production system architecture. Map callers and control inputs to orchestration, execution dependencies and outcomes. Separate request and governance flows. Name interfaces on cross-track links."
            default: "Data lineage architecture. One source per row. Show ingestion semantics and processing tiers, then specific data products. Identify batch vs streaming. Distinguish lineage from controls."
            }
            return """
            Selected style: \(rawValue). For drawings set layout to "\(rawValue)". \(intent)
            Exactly THREE semantic panels from left to right, with groups = [left title, center title, right title].
            Each title is a distinct descriptive phrase, <=9 Chinese or 20 Latin characters, no numbering.
            Use FOUR grid columns numbered 0,1,2,3. Column 0 is the left panel. Columns 1 AND 2
            are the wider middle panel, showing two distinct parts of the core method. Column 3 is the right panel.
            Use aligned rows starting at 0. Aim for 4-5 rows and 16-20 useful nodes when supported.
            Put related inputs, transformations and outcomes in the SAME row. Prioritize adjacent links.
            Connect rows only for real dependencies. Avoid long diagonal arrows and repeated edge labels.
            Each node: rectangle, short label, concrete complementary detail (<=13 Chinese or 26 Latin characters).
            Dense means more information per relationship. Never add filler, placeholder metrics or invented claims.
            If the source is smaller, preserve it faithfully. Do not encode positions, group names or icon names in node labels.
            """
        }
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
        asked. Always keep the user's actual relationships. groups is [] except for named layers,
        swimlanes and three-panel figures. If asked for a dense three-panel diagram use paper for methods,
        experiment for ablations, platform for systems or dataflow for data lineage. For these four,
        specify exactly 3 group titles covering columns [0], [1,2], [3], respectively. Align related
        steps in 4-5 rows of short labels and concrete details when supported by the source. Keep rows/columns contiguous and avoid more than 6 columns by default.
        """
        return layout + (self == .auto ? "\nChoose the layout that best explains the request."
            : "\nSelected style: \(rawValue). For any diagram, set layout to \(rawValue) and follow its composition.")
    }
}
#endif
