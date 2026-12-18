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
        switch self {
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
