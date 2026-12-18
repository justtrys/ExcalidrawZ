#if os(macOS) && CODEX_DESKTOP
import Foundation

extension CodexLayout {
    /// The paper figure uses miniature diagrams of the operation itself,
    /// rather than a second written description of it.
    func methodMark(for node:Node,at x:Int,y:Int,ink:Ink,group:String) -> [Item] {
        let label = node.label.lowercased()
        func has(_ words:String...) -> Bool { words.contains { label.contains($0) } }
        let visual = Self.ink(.blue), language = Self.ink(.orange), joint = Self.ink(.violet)
        var marks = [Item]()
        func tile(_ a:Int,_ b:Int,_ w:Int,_ h:Int,_ fill:String,_ outline:String = "transparent",circle:Bool = false) {
            var shape = square(x+a,y+b,w,h,fill:fill,group:group)
            shape["strokeColor"] = outline
            if circle { shape["type"] = "ellipse" }
            marks.append(shape)
        }
        func path(_ points:[[Int]],_ color:String,_ fill:String = "transparent",width:Double = 1.8) {
            let a = points[0], xs = points.map { $0[0] }, ys = points.map { $0[1] }
            marks.append(["type":"line","x":x+a[0],"y":y+a[1],
                          "width":xs.max()!-xs.min()!,"height":ys.max()!-ys.min()!,
                          "points":points.map { [$0[0]-a[0],$0[1]-a[1]] },
                          "strokeColor":color,"backgroundColor":fill,"fillStyle":"solid",
                          "strokeWidth":width,"roughness":0,"groupIds":[group]] as Item)
        }
        func picture(_ a:Int,_ b:Int,_ tone:Ink) {
            tile(a,b,50,37,"#ffffff",tone.strong)
            tile(a+3,b+3,44,31,tone.wash)
            tile(a+7,b+7,9,9,language.strong,circle:true)
            path([[a+3,b+30],[a+14,b+20],[a+22,b+25],[a+34,b+11],[a+47,b+24],
                  [a+47,b+34],[a+3,b+34],[a+3,b+30]],tone.strong,tone.light,width:1.4)
        }
        func encoder(_ a:Int,_ b:Int,_ h:Int,_ tone:Ink) {
            for i in 0...2 { tile(a+6*i,b+3,4,h-6,i == 0 ? tone.light : tone.strong) }
            path([[a+22,b],[a+48,b+h/4],[a+48,b+3*h/4],[a+22,b+h],[a+22,b]],tone.strong,tone.light)
            path([[a+48,b+h/2],[a+57,b+h/2]],tone.strong)
            for i in 0...2 { tile(a+57,b+h/2-10+7*i,6,6,i == 1 ? joint.strong : tone.strong) }
        }
        if has("双塔","编码器","编码","encoder","投影") && !has("更新") {
            if has("双塔","双路","多模态") {
                encoder(1,3,27,visual)
                encoder(1,38,27,language)
            } else { encoder(1,10,48,has("文本","text","语言") ? language : visual) }
        } else if has("样本对","图文对","图文样本","pair") {
            picture(0,4,visual)
            tile(17,34,49,28,"#ffffff",language.strong)
            for i in 0...2 { tile(23,40+i*6,i == 2 ? 21 : 34,3,language.strong) }
        } else if has("矩阵","配对","损失","相似性","matrix","loss") {
            for r in 0...3 {
                for c in 0...3 {
                    let fill = r == c ? joint.strong : (r+c)%3 == 0 ? visual.light : joint.light
                    tile(11+14*c,11+14*r,12,12,fill)
                }
                tile(2,11+14*r,5,12,visual.strong)
                tile(11+14*r,2,12,5,language.strong)
            }
            if has("损失","loss") {
                path([[6,19],[60,19],[55,14]],joint.dark)
                path([[19,6],[19,60],[14,55]],joint.dark)
            }
        } else if has("邻","检索","搜索","retrieval","search","特征","共享表示","归一化","embedding","聚类") {
            tile(9,10,48,48,joint.wash,joint.strong,circle:true)
            for (a,b) in [(29,17),(19,32),(36,41),(48,34),(5,54),(55,6)] {
                tile(a,b,7,7,visual.strong,circle:true)
            }
            for (a,b) in [(36,18),(26,38),(48,24),(15,22),(57,45)] {
                tile(a,b,6,6,language.strong)
            }
            if has("归一化","表示","特征") {
                path([[34,34],[31,21]],visual.strong)
                path([[34,34],[50,27]],language.strong)
                path([[34,34],[39,44]],visual.strong)
            } else {
                path([[27,32],[31,28],[35,32],[31,36],[27,32]],joint.dark,joint.strong)
            }
        } else if has("图库","图像","photo","image","候选集") {
            picture(16,6,ink); picture(8,15,ink); picture(0,24,visual)
        } else if has("索引","index","缓存") {
            for i in 0...3 {
                tile(3,6+i*15,60,11,"#ffffff",ink.strong)
                for j in 0...4 {
                    tile(8+j*11,9+i*15,6,5,i == j ? joint.strong : visual.light)
                }
            }
        } else if has("更新","迭代","梯度","update","optim") {
            path([[6,32],[10,18],[22,8],[41,6],[54,15],[58,27]],language.strong,width:3)
            path([[47,22],[58,28],[62,15]],language.strong,width:3)
            path([[61,36],[55,51],[41,61],[24,60],[12,50],[9,39]],visual.strong,width:3)
            path([[4,51],[9,38],[21,43]],visual.strong,width:3)
            for i in 0...2 { tile(20+i*10,23+i%2*6,8,19-i%2*4,joint.strong) }
        } else if has("查询","文本","query","text") {
            path([[2,9],[64,9],[64,48],[29,48],[14,61],[14,48],[2,48],[2,9]],language.strong,language.wash)
            for i in 0...2 { tile(11,18+i*9,i == 2 ? 26 : 41,4,language.strong) }
        } else {
            let art = glyph(for:node,at:0,y:0,ink:ink,group:group)
            for var item in art {
                for key in ["width","height","x","y"] {
                    if let v = item[key] as? Int {
                        item[key] = (key == "x" ? x+5 : key == "y" ? y+5 : 0)+v*4/3
                    }
                }
                if let pp = item["points"] as? [[Int]] { item["points"] = pp.map { $0.map { $0*4/3 } } }
                marks.append(item)
            }
        }
        return marks
    }

    /// Compact, editable vector marks. Each mark is grouped with its own
    /// node. No external icon fonts, rasterized labels or linked assets.
    func glyph(for node:Node,at x:Int,y:Int,ink:Ink,group:String) -> [Item] {
        let label = node.label.lowercased()
        func has(_ words:String...) -> Bool { words.contains { label.contains($0) } }
        var drawing = [Item]()
        let strong = ink.strong, light = ink.light
        func stroke(_ p:[[Int]],_ color:String? = nil,weight:Double = 2.4,fill:String = "transparent") {
            let a = p[0], xs = p.map { $0[0] }, ys = p.map { $0[1] }
            drawing.append(["type":"line","x":x+a[0],"y":y+a[1],
                            "width":xs.max()!-xs.min()!,"height":ys.max()!-ys.min()!,
                            "points":p.map { [$0[0]-a[0],$0[1]-a[1]] },
                            "strokeColor":color ?? strong,"backgroundColor":fill,"fillStyle":"solid",
                            "strokeWidth":weight,"roughness":0,"groupIds":[group]] as Item)
        }
        func box(_ a:Int,_ b:Int,_ w:Int,_ h:Int,fill:String = "#ffffff",border:Bool = true,oval:Bool = false) {
            var mark = rect(x+a,y+b,w,h,fill:fill,stroke:border ? strong : "transparent",group:group)
            mark["roundness"] = nil
            mark["strokeWidth"] = 2
            if oval { mark["type"] = "ellipse" }
            else if w > 12 && h > 12 { mark["roundness"] = ["type":3,"value":3] }
            drawing.append(mark)
        }
        func dot(_ a:Int,_ b:Int,_ radius:Int,_ color:String) {
            box(a-radius,b-radius,radius*2,radius*2,fill:color,border:false,oval:true)
        }
        func stack() {
            for offset in [16,8,0] {
                stroke([[1,13+offset],[21,3+offset],[41,13+offset],[21,23+offset],[1,13+offset]],
                       fill:offset == 0 ? light : "#ffffff")
            }
        }
        if has("相似度","矩阵","matrix","tensor","损失","对比","匹配","特征","配对","分区") {
            for r in 0...2 {
                for c in 0...2 {
                    box(2+c*13,2+r*13,11,11,fill:r == c ? strong : light,border:false)
                }
            }
        } else if has("向量","归一","表示","嵌入","embedding","token") && !has("索引") {
            for i in 0...4 {
                let h = [15,27,18,36,24][i]
                box(2+8*i,(42-h)/2,5,h,fill:i.isMultiple(of:2) ? strong : ink.dark,border:false)
            }
        } else if has("图像","图库","图文","图片","视觉","image","photo","视频") && !has("编码") {
            box(6,3,34,29,fill:light)
            box(1,9,34,29)
            dot(11,18,4,strong)
            stroke([[3,34],[13,25],[18,30],[25,20],[34,30]])
        } else if has("权限","安全","鉴权","策略","授权","验证","认证","隔离","合规","auth","guard","约束","校验") {
            stroke([[21,1],[37,7],[37,21],[33,30],[21,40],[9,30],[5,21],[5,7],[21,1]],fill:light)
            stroke([[13,20],[19,26],[30,14]],weight:3)
        } else if has("检索","搜索","查找","search","查询","召回","盲审","审计","追踪","检查") {
            box(2,2,27,27,fill:light,oval:true)
            stroke([[26,26],[39,39]],weight:4)
            stroke([[10,17],[14,13],[21,13]],weight:2)
        } else if has("网关","工作台","面板","看板","网页","用户端","web","dashboard","系统","应用","服务端") {
            box(1,4,40,28,fill:ink.wash)
            stroke([[1,12],[41,12]])
            dot(6,8,2,strong); dot(12,8,2,strong)
            stroke([[15,25],[21,19],[27,23],[34,16]])
            stroke([[21,32],[21,38]]); stroke([[12,38],[30,38]])
        } else if has("漏斗","筛选","过滤","截断","缩小","采样","filter","去重") {
            stroke([[1,6],[41,6],[25,24],[25,36],[17,40],[17,24],[1,6]],fill:light)
            stroke([[11,14],[31,14]])
        } else if has("时延","时间","耗时","性能","效率","成本","开销","延迟","latency","time") {
            box(3,5,34,34,fill:light,oval:true)
            stroke([[20,11],[20,23],[29,26]],weight:3)
            stroke([[15,1],[25,1]])
        } else if has("告警","预警","异常","故障","风险","error","alert") {
            stroke([[21,1],[41,38],[1,38],[21,1]],fill:light)
            stroke([[21,14],[21,25]],weight:3); dot(21,31,2,strong)
        } else if has("库","存储","缓存","索引","快照","仓库","存档","cache","sql","database","db","store","湖仓") {
            box(4,6,34,29,fill:light)
            box(4,1,34,11,oval:true)
            stroke([[4,18],[12,22],[30,22],[38,18]])
            stroke([[4,33],[12,38],[30,38],[38,33]],fill:light)
        } else if has("数据","维表","批量","记录","元数据","清单","表格","tabular","table","名次","排名","相关结果") {
            box(1,5,40,32)
            box(1,5,40,8,fill:strong,border:false)
            stroke([[1,21],[41,21]]); stroke([[1,29],[41,29]])
            stroke([[14,13],[14,37]])
        } else if has("模型","编码","推理","执行","解码","训练","分类器","计算","双塔","model","gpu","llm","encoder") {
            for i in [9,21,33] {
                stroke([[i,1],[i,41]],weight:2)
                stroke([[1,i],[41,i]],weight:2)
            }
            box(6,6,30,30,fill:light)
            box(14,14,14,14,fill:strong,border:false)
        } else if has("编排","路由","调度","接口","注册","节点","分发","代理","集群","网络","graph","api","agent","route") {
            stroke([[7,33],[21,8],[35,33],[7,33]])
            for (a,b) in [(7,33),(21,8),(35,33)] { box(a-6,b-6,12,12,fill:light,oval:true) }
            dot(21,8,3,strong)
        } else if has("转化","接入","传输","事件","合并","同步","变更","流","cdc","stream","采集","更新","消息") {
            for i in 0..<3 {
                let v = 7 + i*14, reverse = i == 1
                stroke([[reverse ? 39 : 3,v],[reverse ? 3 : 39,v]])
                let a = reverse ? 3 : 39, b = reverse ? 9 : 33
                stroke([[b,v-5],[a,v],[b,v+5]])
            }
        } else if has("条件","参数","配置","实验","调整","对照","移除","变量","设置","控制","复用","config","option") {
            for (i,k) in [13,30,17].enumerated() {
                let v = 7+i*14
                stroke([[2,v],[40,v]]); box(k-5,v-5,10,10,fill:light,oval:true)
            }
        } else if has("文本","资料","文档","知识","报告","结果","说明","答案","查询","答复","响应","回执","单","证据","事实","基准","画像","结果","清单","假设","doc","text","file") {
            stroke([[6,2],[26,2],[36,12],[36,40],[6,40],[6,2]],fill:ink.wash)
            stroke([[26,2],[26,12],[36,12]])
            stroke([[12,18],[29,18]]); stroke([[12,25],[29,25]]); stroke([[12,32],[23,32]])
        } else {
            stack()
        }
        return drawing
    }
}
#endif
