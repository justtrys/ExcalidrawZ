#if os(macOS) && CODEX_DESKTOP
import Foundation

extension CodexStyle {
    /// Original, local examples. They are editable and never sent to a model
    /// merely by opening the gallery.
    var exampleDiagram: CodexDiagram {
        typealias Diagram = CodexDiagram
        var nodes = [Diagram.Node](), edges = [Diagram.Edge]()
        func node(_ label:String,_ col:Int,_ row:Int,_ tint:Diagram.Tint = .blue,
                  _ shape:Diagram.Shape = .rectangle,_ detail:String = "") {
            nodes.append(.init(id:"\(nodes.count)",label:label,shape:shape,color:tint,
                               column:col,row:row,detail:detail))
        }
        func link(_ a:Int,_ b:Int,_ label:String = "") {
            edges.append(.init(from:"\(a)",to:"\(b)",label:label))
        }
        func scene(_ title:String,_ note:String,_ groups:[String] = []) -> Diagram {
            .init(message:"",nodes:nodes,edges:edges,title:title,subtitle:note,layout:self,groups:groups)
        }
        // Grid columns 1 and 2 share a single middle panel. References
        // between tracks are explicit, never inferred by the renderer.
        func track(_ a:(String,String),_ b:(String,String),_ c:(String,String),_ d:(String,String)) {
            let start = nodes.count
            for (col,content) in [a,b,c,d].enumerated() {
                node(content.0,col,start/4,[.blue,.violet,.violet,.green][col],.rectangle,content.1)
                if col > 0 { link(start+col-1,start+col) }
            }
        }
        switch self {
        case .paper:
            track(("图文样本对","图像与对应的描述"),("双塔编码","视觉塔与文本塔独立提取"),
                  ("向量归一化","得到单位向量 V 与 T"),("共享表示","图像与文本可直接比较"))
            track(("批内配对关系","对角为正，其余作为负例"),("相似度矩阵","S = V Tᵀ / τ"),
                  ("双向对比损失","按行与列计算交叉熵"),("更新编码器","联合优化图像塔与文本塔"))
            track(("候选图库","为每张图保留唯一标识"),("离线图像编码","复用训练后的视觉塔"),
                  ("建立向量索引","存储单位向量与图像 ID"),("候选集维护","新图入库时更新索引"))
            track(("自然语言查询","例如，山谷中的红色列车"),("在线文本编码","复用训练后的文本塔"),
                  ("近邻检索","按余弦相似度排序"),("Top-K 图像","返回匹配图像及相似度"))
            link(2,5,"特征"); link(10,14,"索引")
            return scene("图文双塔检索如何对齐两种模态","训练时用成对样本学习共同的坐标系，检索时只需编码查询文本并搜索预先建立的图像索引。",
                         ["训练与检索输入","跨模态对齐与检索","学习目标与应用"])
        case .experiment:
            track(("完整系统","检索、重排与引用生成"),("固定实验条件","共享语料、问题与模型"),
                  ("记录基线","同一测试集分题记录"),("对照基准","保留逐题证据与调用耗时"))
            track(("移除重排器","其余生成参数保持不变"),("按召回顺序截断","输入片段数量保持相同"),
                  ("首个相关结果","统计平均倒数排名 MRR"),("排序贡献","相关证据是否更靠前？"))
            track(("移除引用约束","复用相同的检索结果"),("自由生成答案","仅取消强制引用指令"),
                  ("证据支持率","盲审可核实的事实陈述"),("事实一致性","无依据的陈述是否增多？"))
            track(("缩小候选集","固定最终送入的片段数"),("减少重排输入","只调整初始召回数量"),
                  ("召回与时延","记录 Recall@K 与 P95"),("性能取舍","加速是否伴随证据遗漏？"))
            return scene("检索增强问答的单因素消融设计","以完整系统为参照，在同一批问题上逐项改变配置。右栏列出要检验的假设，结论需由测量结果支持。",
                         ["对照与消融组","受控操作与评估指标","可检验的问题"])
        case .platform:
            track(("业务工作台","企业单点登录与会话"),("接入网关","令牌校验与租户限流"),
                  ("智能体编排","检索、工具与模型调度"),("业务答复","流式输出并返回引用来源"))
            track(("知识库同步","文档变更与访问控制表"),("解析与切分","提取段落并继承权限"),
                  ("混合检索","关键词与向量联合召回"),("证据片段","保留版本、页码与出处"))
            track(("工具注册","接口定义与作用域"),("权限策略","敏感操作需人工确认"),
                  ("隔离执行","按授权范围调用业务 API"),("执行回执","关联请求编号与处理结果"))
            track(("模型接入","服务端点与能力声明"),("模型路由","按能力、健康度和预算选择"),
                  ("推理服务","流式生成与超时控制"),("模型响应","返回生成内容与用量"))
            track(("运营策略","租户预算与异常阈值"),("审计采集","汇集调用轨迹与用量"),
                  ("监控与告警","关联时延、错误和成本"),("值班工单","附追踪标识与处置记录"))
            link(6,2,"证据"); link(2,10,"调用"); link(2,13,"推理"); link(14,18,"用量")
            return scene("企业智能体平台的服务边界","网关识别租户，编排服务按权限调用知识库、工具与模型。响应、来源和执行回执通过请求编号关联。",
                         ["渠道与配置入口","服务编排与资源执行","业务交付与运营"])
        case .dataflow:
            track(("订单交易库","主键为订单与明细编号"),("CDC 变更捕获","增量日志写入原始层"),
                  ("净额汇总","按变更版本去重并扣退款"),("营收看板","按渠道展示已结算净额"))
            track(("行为事件流","曝光、点击与支付事件"),("流式接入","校准事件时间与水位线"),
                  ("会话聚合","按事件标识去重并分窗"),("转化漏斗","查看各阶段的用户流失"))
            track(("商品主数据","SKU、品类与有效期"),("批量同步","校验快照与字段映射"),
                  ("商品维表","按生效区间保留历史版本"),("商品画像","提供统一的品类口径"))
            track(("仓库库存快照","仓库、SKU 与盘点时间"),("增量合并","按仓库和 SKU 更新"),
                  ("可售库存","扣减预占量并关联品类"),("补货预警","定位低于安全库存的商品"))
            track(("质量规则库","主键、范围和新鲜度"),("质量检查","核对分区与重复记录"),
                  ("异常隔离","单独保存问题行与原因"),("质量工单","记录责任人和重放范围"))
            link(10,14,"品类"); link(13,17,"分区")
            return scene("零售湖仓的批流数据链路","交易变更和实时事件与离线快照分别接入。商品维度统一分析口径，异常记录进入独立处理流程。",
                         ["业务源与数据契约","数据接入与分层加工","数据产品与处置"])
        case .flow, .auto:
            node("提交订单",0,0,.blue,.ellipse)
            node("支付成功？",1,0,.orange,.diamond)
            node("仓库发货",2,0,.blue,.rectangle,"生成运单")
            node("完成签收",3,0,.green,.ellipse)
            node("提醒重新支付",1,1,.pink)
            node("关闭订单",2,1,.gray,.ellipse)
            link(0,1); link(1,2,"是"); link(2,3); link(1,4,"否"); link(4,5,"逾期")
            return scene("订单履约流程","支付成功进入发货环节，逾期未支付则关闭订单")
        case .architecture:
            node("网页端",0,0,.blue,.rectangle,"提交问题")
            node("问答网关",1,0,.violet,.rectangle,"鉴权与请求编排")
            node("向量检索",2,0,.green,.rectangle,"查找相关片段")
            node("模型推理",2,1,.green,.rectangle,"组织回答与引用")
            node("向量索引",3,0,.orange,.rectangle,"语义向量")
            node("文档库",3,1,.orange,.rectangle,"原文与出处")
            link(0,1,"提问"); link(1,2,"查询"); link(2,4,"召回"); link(2,3,"上下文"); link(3,5,"溯源")
            return scene("知识库问答架构","检索相关资料，在生成回答时保留原文出处",["用户入口","接入层","检索与生成","数据层"])
        case .mind:
            for text in ["新产品发布","用户洞察","产品准备","渠道推广","数据复盘",
                         "访谈核心用户","梳理痛点","完成灰度测试","确认定价",
                         "制作演示视频","发布使用指南","分析激活率","回访流失用户"] {
                node(text,0,0)
            }
            for i in 1...4 { link(0,i); link(i,2*i+3); link(i,2*i+4) }
            return scene("发布前后要做什么","从用户需求出发，用上线后的反馈验证产品假设")
        case .swimlane:
            node("提交申请",0,0)
            node("核对凭证",1,1)
            node("材料齐全？",2,1,.orange,.diamond)
            node("补交资料",2,0)
            node("原路退款",3,2)
            node("确认到账",4,0,.green,.ellipse)
            link(0,1); link(1,2); link(2,3,"否"); link(3,1,"复核"); link(2,4,"是"); link(4,5)
            return scene("退款审批与交接","客服核实凭证，财务完成退款，顾客确认到账",["顾客","客服","财务"])
        case .timeline:
            node("需求调研",0,0,.blue,.rectangle,"第 1 周 · 问题清单")
            node("原型验证",1,0,.violet,.rectangle,"第 2 周 · 可点击原型")
            node("小范围内测",2,0,.green,.rectangle,"第 3 周 · 测试报告")
            node("正式发布",3,0,.orange,.rectangle,"第 4 周 · 上线版本")
            link(0,1); link(1,2); link(2,3)
            return scene("四周产品迭代计划","每周交付一个可以评审的成果")
        case .sketch:
            node("一键试用",0,0,.orange,.rectangle,"先体验，再注册")
            node("提供起点",1,0,.blue,.rectangle,"从一份真实示例开始")
            node("及时确认",2,0,.green,.rectangle,"保存后给出明确反馈")
            node("减少选项",0,1,.pink,.rectangle,"首屏只保留核心入口")
            node("就地引导",1,1,.violet,.rectangle,"在需要时解释下一步")
            node("允许反悔",2,1,.orange,.rectangle,"错误操作可以撤销")
            return scene("让第一次使用更顺畅","六个可以用原型快速验证的想法")
        }
    }
}
#endif
