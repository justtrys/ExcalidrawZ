#if os(macOS) && CODEX_DESKTOP
import Foundation
import CoreText

/// A proposed graph carries meaning and a coarse grid only. The client chooses
/// geometry, fonts, colors, port positions, obstacle avoidance and reading order.
struct CodexLayout {
    typealias Node = CodexDiagram.Node
    typealias Tint = CodexDiagram.Tint
    typealias Item = [String:Any]

    let diagram: CodexDiagram
    let style: CodexStyle

    struct Box {
        let node: Node
        let key: String
        var x: Int
        var y: Int
        let w: Int
        let h: Int
        var tone: Tint
        var depth = 0
        var left: Int { x - w/2 }
        var right: Int { x + w/2 }
        var top: Int { y - h/2 }
        var bottom: Int { y + h/2 }
    }

    struct Ink {
        let strong: String
        let light: String
        let wash: String
        let dark: String
        init(_ a: String, _ b: String, _ c: String, _ d: String) {
            strong = a; light = b; wash = c; dark = d
        }
    }

    static let accents: [Tint] = [.blue,.violet,.green,.orange,.pink,.gray]
    static func ink(_ tint: Tint) -> Ink {
        switch tint {
        case .blue:   Ink("#336BD6","#E3EEFF","#F1F6FF","#153D81")
        case .green:  Ink("#09856D","#D9F6EC","#EDF9F5","#075A4A")
        case .violet: Ink("#7454CE","#EEE8FF","#F6F3FF","#4C3299")
        case .orange: Ink("#CB7318","#FFF0CB","#FFFAEB","#84420D")
        case .pink:   Ink("#CB4966","#FFE5EC","#FFF4F6","#932849")
        case .gray:   Ink("#68798F","#EBEFF5","#F7F9FC","#344458")
        }
    }

    init(diagram: CodexDiagram, style: CodexStyle) {
        self.diagram = diagram
        let suggested = diagram.layout ?? .flow
        self.style = style == .auto ? (suggested == .auto ? .flow : suggested) : style
    }

    func make() -> [Item] {
        guard !diagram.nodes.isEmpty else { return [] }
        if style.isTriptych { return triptych() }
        var decor = [Item]()
        let boxes = style == .mind ? mindMap() : grid(decor:&decor)
        let byID = Dictionary(uniqueKeysWithValues:boxes.map { ($0.node.id,$0) })
        var cards = [Item](), labeled = [Item]()
        for box in boxes { draw(box, cards:&cards, labeled:&labeled) }
        var router = CodexRouter(boxes:boxes,style:style)
        var arrows = [Item]()
        for edge in diagram.edges {
            guard let from = byID[edge.from], let to = byID[edge.to] else { continue }
            let color = style == .mind ? Self.ink(to.tone).strong :
                (to.tone == .pink || (from.node.shape == .diamond && to.tone == .green)) ?
                    Self.ink(to.tone).strong : (style == .sketch ? "#514A41" : "#576A84")
            arrows.append(router.arrow(edge,from:from,to:to,ink:color))
        }
        let x = min(boxes.map(\.left).min() ?? 0,decor.compactMap { $0["x"] as? Int }.min() ?? Int.max)
        let y = min(boxes.map(\.top).min() ?? 0,decor.compactMap { $0["y"] as? Int }.min() ?? Int.max)
        let top = min(y,router.top)
        let width = max(420,(boxes.map(\.right).max() ?? 0) - x)
        let header = heading(x:x,y:top-(style == .sketch ? 16 : 0),width:width)
        // Explicit text boxes go before expanded container/label pairs so
        // ExcalidrawZ can apply their exact text box widths by array index.
        return header + decor + cards + labeled + arrows
    }

    private func grid(decor: inout [Item]) -> [Box] {
        let nodes = diagram.nodes
        let xs = Array(Set(nodes.map(\.column))).sorted()
        let ys = Array(Set(nodes.map(\.row))).sorted()
        var used = Set<Int>()
        var cells = [(col:Int,row:Int)]()
        let columns = Int(ceil(Double(nodes.count) / ceil(Double(nodes.count)/4)))
        let collapsed = Set(nodes.map { $0.row * 64 + $0.column }).count * 2 < nodes.count
        let infer = (style == .architecture || style == .flow) && (collapsed ||
            (diagram.layout == .mind && style != .mind) || (diagram.layout == .sketch && diagram.edges.isEmpty))
        let inferred = infer ? inferredCells() : []
        let wrapChain = style == .flow && xs.count > 6 && ys.count == 1 &&
            nodes.count == xs.count && diagram.edges.count == nodes.count-1 &&
            zip(nodes,nodes.dropFirst()).allSatisfy { a,b in
                diagram.edges.contains { $0.from == a.id && $0.to == b.id }
            }
        for (index,node) in nodes.enumerated() {
            var c = xs.firstIndex(of:node.column) ?? 0
            var r = ys.firstIndex(of:node.row) ?? 0
            if infer {
                (c,r) = inferred[index]
            } else if style == .timeline || wrapChain {
                r = index / columns
                c = r.isMultiple(of:2) ? index % columns : columns - 1 - index % columns
            } else if style == .sketch && diagram.edges.isEmpty {
                let count = min(3,max(1,Int(ceil(sqrt(Double(nodes.count))))))
                c = index % count; r = index / count
            }
            while !used.insert(r*64+c).inserted {
                if style == .swimlane { c += 1 } else { r += 1 }
            }
            cells.append((c,r))
        }
        let cols = (cells.map(\.col).max() ?? 0)+1
        let rows = (cells.map(\.row).max() ?? 0)+1
        let cardStyle = style == .timeline || style == .sketch
        let baseWidth = cardStyle ? 244 : style == .architecture ? 206 : 202
        let widest = nodes.map {
            max(Self.measuredWidth($0.label,size:cardStyle ? 21 : 19),
                Self.measuredWidth($0.detail ?? "",size:16))
        }.max() ?? 0
        let adaptive = min(baseWidth+76,widest+34)
        let w = max(baseWidth,adaptive+adaptive%2)
        let phases = diagram.groups ?? []
        let laneNames = phases.map { Self.lines($0,units:13) }
        let headerNames = phases.map { Self.lines($0,units:(w-6)/10) }
        let maxLaneLines = laneNames.map(\.count).max() ?? 1
        let headerExtra = max(0,(headerNames.map(\.count).max() ?? 1)-1)*24
        // Reserve the space before routing. Otherwise Excalidraw expands a
        // bound diamond or ellipse after its arrows have already been placed.
        var h = cardStyle ? 134 : 84
        var diamondHeight = 116
        for node in nodes {
            let detail = (node.detail ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            if cardStyle || (node.shape == .rectangle && !detail.isEmpty) {
                let size = cardStyle ? 21 : 19
                let titles = Self.lines(node.label,units:(w-30)*2/size).count
                let details = Self.lines(detail,units:(w-30)/8).count
                let content = titles*(size+4) + details*20 + (details == 0 ? 0 : 7)
                h = max(h,content + (style == .timeline ? 72 : style == .sketch ? 48 : 30))
            } else {
                let decision = node.shape == .diamond
                let width = decision ? max(218,w) : w
                let size = Self.labelSize(node,decision:decision)
                let count = Self.caption(node,width:width,size:size,shape:node.shape).count
                let block = (size+4)*count
                if decision { diamondHeight = max(diamondHeight,block*2+28) }
                else { h = max(h,node.shape == .ellipse ? (block*3)/2+24 : block+24) }
            }
        }
        h = max(h,diamondHeight-32)
        if style == .swimlane { h = max(h,maxLaneLines*23-22) }
        h += h%2
        let wideLinks = diagram.edges.contains { $0.label.count > 5 }
        let dx = w + (style == .architecture ? 162 : style == .sketch && diagram.edges.isEmpty ? 34 : 110)
            + (wideLinks ? 42 : 0)
        let dy = h + (style == .swimlane ? 88 : style == .sketch && diagram.edges.isEmpty ? 44 : 94)
            + (wideLinks ? 36 : 0)
        let colSizes = Dictionary(grouping:cells,by:\.col).mapValues(\.count)
        let depth = style == .architecture ? colSizes.values.max() ?? 1 : rows
        var result = [Box]()
        for (i,node) in nodes.enumerated() {
            let c = cells[i].col, r = cells[i].row
            let shape = node.shape
            let decision = shape == .diamond && !cardStyle
            let width = decision ? max(218,w) : w
            let height = decision ? max(h,diamondHeight) : h
            var y = r*dy
            var tint = node.color
            if style == .architecture {
                let same = cells.indices.filter { cells[$0].col == c }.sorted { cells[$0].row < cells[$1].row }
                let offset = (depth-same.count)*dy/2
                y = (same.firstIndex(of:i) ?? 0)*dy+offset
                tint = Self.accents[c % Self.accents.count]
            } else if style == .swimlane {
                tint = Self.accents[r % Self.accents.count]
            } else if style == .timeline {
                tint = Self.accents[i % Self.accents.count]
            } else if style == .sketch {
                tint = [.orange,.blue,.green,.pink,.violet,.orange][i % 6]
            } else if decision {
                tint = .orange
            }
            result.append(Box(node:node,key:"n\(i)",x:c*dx,y:y,w:width,h:height,tone:tint,depth:i))
        }
        let rail = h/2+38
        if style == .architecture {
            for c in 0..<cols {
                let ink = Self.ink(Self.accents[c % Self.accents.count])
                let left = c*dx-w/2-29, top = -rail-60-headerExtra
                let name = phases.indices.contains(c) && diagram.layout == .architecture ? phases[c] : ""
                let title = name.isEmpty ? "层级 \(c+1)" : headerNames[c].joined(separator:"\n")
                let group = "band\(c)"
                decor += [
                    rect(left,top,w+58,(depth-1)*dy+2*rail+60+headerExtra,fill:ink.wash,stroke:"transparent",group:group),
                    rect(left+22,top+22,8,24,fill:ink.strong,stroke:"transparent",group:group),
                    text(title,left+43,top+21,w-2,20,ink.dark,group:group),
                    line(left+22,top+66+headerExtra,w+14,0,ink.light,group:group)
                ]
            }
        }
        if style == .swimlane {
            for r in 0..<rows {
                let ink = Self.ink(Self.accents[r % Self.accents.count])
                let left = -w/2-205, top = r*dy - (dy-16)/2
                let name = phases.indices.contains(r) && diagram.layout == .swimlane ? phases[r] : ""
                let lines = name.isEmpty ? ["角色 \(r+1)"] : laneNames[r]
                let group = "lane\(r)"
                decor += [
                    rect(left,top,(cols-1)*dx+w+250,dy-16,fill:ink.wash,stroke:"transparent",group:group),
                    rect(left+16,top+18,6,dy-52,fill:ink.strong,stroke:"transparent",group:group),
                    text(lines.joined(separator:"\n"),left+33,r*dy-12*lines.count,127,18,ink.dark,group:group),
                    line(left+160,top+20,0,dy-56,ink.light,group:group)
                ]
            }
        }
        return result
    }

    /// Balance whole subtrees on the left and right. A BFS forest also gives
    /// sensible positions for disconnected notes and cyclic user graphs.
    private func mindMap() -> [Box] {
        let nodes = diagram.nodes
        let index = Dictionary(uniqueKeysWithValues:nodes.enumerated().map { ($1.id,$0) })
        let targets = Set(diagram.edges.map(\.to))
        let root = nodes.firstIndex { !targets.contains($0.id) } ?? 0
        var kids = [[Int]](repeating:[],count:nodes.count)
        var seen: Set<Int> = [root], queue = [root], cursor = 0
        while cursor < queue.count {
            let i = queue[cursor]; cursor += 1
            for edge in diagram.edges where edge.from == nodes[i].id {
                if let j = index[edge.to], seen.insert(j).inserted { kids[i].append(j); queue.append(j) }
            }
            if cursor == queue.count, let j = nodes.indices.first(where:{ !seen.contains($0) }) {
                seen.insert(j); kids[root].append(j); queue.append(j)
            }
        }
        var weight = [Int](repeating:1,count:nodes.count)
        for i in queue.reversed() where !kids[i].isEmpty { weight[i] = kids[i].reduce(0) { $0+weight[$1] } }
        var sides = [[Int](),[Int]()], heights = [0,0]
        for i in kids[root] {
            let side = heights[0] <= heights[1] ? 0 : 1
            sides[side].append(i)
            heights[side] += weight[i]
        }
        let maxLines = nodes.map { Self.caption($0,width:168,size:19,shape:.rectangle).count }.max() ?? 1
        let step = 90 + max(0,maxLines-2)*24
        var result = [Box(node:nodes[root],key:"n\(root)",x:0,y:0,w:220,h:max(96,step),tone:.blue)]
        func place(_ i:Int,_ level:Int,_ y:Int,_ side:Int,_ tone:Tint) {
            result.append(Box(node:nodes[i],key:"n\(i)",x:side*(level*276+34),
                              y:y+weight[i]*step/2,w:level == 1 ? 176 : 168,
                              h:level == 1 ? step-22 : step-30,tone:tone,depth:level))
            var t=y
            for child in kids[i] {
                place(child,level+1,t,side,tone)
                t += weight[child]*step
            }
        }
        for side in 0...1 {
            var y = -heights[side]*step/2
            for i in sides[side] {
                let idx = kids[root].firstIndex(of:i) ?? 0
                place(i,1,y,side == 0 ? 1 : -1,Self.accents[idx % Self.accents.count])
                y += weight[i]*step
            }
        }
        return result
    }

    private func heading(x:Int,y:Int,width:Int) -> [Item] {
        let title = (diagram.title ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        guard !title.isEmpty else { return [] }
        let subtitle = (diagram.subtitle ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        let primary = style == .sketch ? "#C57822" : style == .swimlane ? "#0E8C7B" : "#4265D8"
        let titleLines = Self.lines(title,units:max(18,(width-36)/17))
        let subLines = Self.lines(subtitle,units:max(26,(width-36)/10))
        let h = titleLines.count*40 + subLines.count*24
        let top = y - h - 38
        var parts = [
            rect(x,top+2,6,h-4,fill:primary,stroke:"transparent",group:"heading"),
            text(titleLines.joined(separator:"\n"),x+20,top,width-20,32,"#182942",group:"heading")
        ]
        if !subtitle.isEmpty {
            parts.append(text(subLines.joined(separator:"\n"),x+21,top+titleLines.count*40+3,width-21,17,"#546780",group:"heading"))
        }
        return parts
    }

    private func draw(_ box:Box, cards:inout [Item], labeled:inout [Item]) {
        let n = box.node, ink = Self.ink(box.tone)
        let note = style == .sketch, step = style == .timeline
        let mind = style == .mind
        let title = n.label.trimmingCharacters(in:.whitespacesAndNewlines)
        let detail = (n.detail ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        let group = "card\(box.key)"
        let l = box.left, t = box.top
        let isDecision = n.shape == .diamond && !mind && !note && !step
        if note || step || (!detail.isEmpty && !isDecision && !mind && n.shape == .rectangle) {
            let surface = note ? ink.light : step ? ink.wash : "#ffffff"
            var body = rect(l,t,box.w,box.h,fill:surface,stroke:note ? ink.dark : ink.strong,group:group)
            body["id"] = box.key
            if note { body["roundness"] = nil; body["roughness"] = 1.25 }
            cards.append(body)
            if note {
                var tape = rect(box.x-39,t-9,78,18,fill:ink.strong,stroke:"transparent",group:group)
                tape["opacity"] = 34
                tape["angle"] = box.depth.isMultiple(of:2) ? -0.055 : 0.045
                cards.append(tape)
            }
            if step {
                cards += [
                    rect(l+16,t+15,45,25,fill:ink.strong,stroke:"transparent",group:group),
                    text(String(format:"%02d",box.depth+1),l+16,t+19,45,15,"#ffffff",center:true,group:group),
                    line(l+75,t+27,box.w-94,0,ink.light,group:group)
                ]
            }
            let size = note || step ? 21 : 19
            let lines = Self.lines(title,units: (box.w-30)*2/size)
            let detailLines = Self.lines(detail,units:(box.w-30)/8)
            let height = lines.count*(size+4)+detailLines.count*20+(detail.isEmpty ? 0 : 7)
            let y = box.y-height/2+(step ? 20 : 0)
            cards.append(text(lines.joined(separator:"\n"),l+12,y,box.w-24,size,ink.dark,center:true,group:group))
            if !detail.isEmpty {
                cards.append(text(detailLines.joined(separator:"\n"),l+12,y+lines.count*(size+4)+7,box.w-24,16,
                                  note ? ink.dark : "#516079",center:true,group:group))
            }
            return
        }

        let root = mind && box.depth == 0
        let leaf = mind && box.depth > 1
        let shape = mind ? "rectangle" : n.shape.rawValue
        if shape == "text" {
            let lines = Self.caption(n,width:box.w,size:19,shape:.text)
            var label = text(lines.joined(separator:"\n"),l,box.y-12*lines.count,box.w,19,ink.dark,center:true,group:group)
            label["id"] = box.key
            cards.append(label)
            return
        }
        let filled = root || (style == .flow && n.shape == .ellipse && box.depth == 0)
        let foreground = filled ? "#ffffff" : ink.dark
        let bg = filled ? (root ? "#263B69" : ink.strong) :
            leaf ? "#ffffff" : (style == .architecture || style == .swimlane) && !isDecision ? "#ffffff" : ink.light
        var item = rect(l,t,box.w,box.h,fill:bg,stroke:leaf ? ink.light : filled ? bg : ink.strong)
        item["type"] = shape
        item["id"] = box.key
        if shape != "rectangle" { item["roundness"] = nil }
        item["strokeWidth"] = leaf ? 1.5 : 2
        let size = root ? 22 : leaf ? 17 : Self.labelSize(n,decision:isDecision)
        let labelText = Self.caption(n,width:box.w,size:size,shape:mind ? .rectangle : n.shape)
            .joined(separator:"\n")
        item["label"] = ["text":labelText,"fontFamily":2,"fontSize":size,
                         "strokeColor":foreground,"textAlign":"center","verticalAlign":"middle"] as Item
        labeled.append(item)
    }

    func rect(_ x:Int,_ y:Int,_ w:Int,_ h:Int,fill:String,stroke:String,group:String? = nil) -> Item {
        var item:Item = ["type":"rectangle","x":x,"y":y,"width":w,"height":h,
                         "roundness":["type":3],"roughness":0,"strokeWidth":1.5,
                         "backgroundColor":fill,"strokeColor":stroke,"fillStyle":"solid"]
        if let group { item["groupIds"] = [group] }
        return item
    }

    func text(_ value:String,_ x:Int,_ y:Int,_ w:Int,_ size:Int,_ color:String,
                      center:Bool = false,group:String) -> Item {
        ["type":"text","x":x,"y":y,"width":w,"text":value,"fontSize":size,"fontFamily":2,
         "textAlign":center ? "center" : "left","verticalAlign":"top","strokeColor":color,
         "roughness":0,"autoResize":false,"groupIds":[group]]
    }

    func line(_ x:Int,_ y:Int,_ dx:Int,_ dy:Int,_ color:String,group:String) -> Item {
        ["type":"line","x":x,"y":y,"width":abs(dx),"height":abs(dy),"points":[[0,0],[dx,dy]],"strokeColor":color,
         "strokeWidth":2,"roughness":0,"groupIds":[group]]
    }

    private static func labelSize(_ node:Node,decision:Bool) -> Int {
        if decision { return node.label.count > 6 || node.detail?.isEmpty == false ? 15 : 17 }
        return node.label.count > 14 ? 17 : 19
    }

    private static func caption(_ n:Node,width:Int,size:Int,shape:CodexDiagram.Shape) -> [String] {
        let inner: Int
        switch shape {
        case .diamond: inner = width/2-12
        case .ellipse: inner = width*7/10-16
        default: inner = width-22
        }
        let units = max(6,inner*2/size)
        return lines(n.label,units:units) + lines(n.detail ?? "",units:units)
    }

    private static func measuredWidth(_ value:String,size:Int) -> Int {
        guard !value.isEmpty else { return 0 }
        let string = NSAttributedString(string:value,attributes:[
            NSAttributedString.Key(kCTFontAttributeName as String):CTFontCreateWithName("Helvetica" as CFString,CGFloat(size),nil)
        ])
        let line = CTLineCreateWithAttributedString(string)
        return Int(ceil(CTLineGetTypographicBounds(line,nil,nil,nil)))
    }

    /// One unit is half an em. Use macOS text metrics for mixed Chinese,
    /// Latin, punctuation and emoji, keeping word breaks where possible.
    static func lines(_ value:String,units:Int) -> [String] {
        let source = value.trimmingCharacters(in:.whitespacesAndNewlines) as NSString
        guard source.length > 0 else { return [] }
        let string = NSAttributedString(string:source as String,attributes:[
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString,20,nil)
        ])
        let typesetter = CTTypesetterCreateWithAttributedString(string)
        func wrap(_ width: Double) -> [String] {
            var result = [String](), offset = 0
            while offset < source.length {
                let length = CTTypesetterSuggestLineBreak(typesetter,offset,width)
                let count = length > 0 ? length : source.rangeOfComposedCharacterSequence(at:offset).length
                let word = source.substring(with:NSRange(location:offset,length:count))
                    .trimmingCharacters(in:.whitespacesAndNewlines)
                if !word.isEmpty { result.append(word) }
                offset += count
            }
            return result
        }
        let available = Double(max(units,2))*10
        let full = wrap(available)
        // Avoid a single orphan glyph on the last line. Find a narrower text
        // measure without adding a line or changing explicit paragraph breaks.
        if (2...6).contains(full.count) && !value.contains(where:\.isNewline) {
            for ratio in [0.55,0.62,0.70,0.78,0.86,0.94] {
                let compact = wrap(available*ratio)
                if compact.count == full.count { return compact }
            }
        }
        return full
    }

    /// Restore a useful reading order when a model repeats coordinates or
    /// the user turns a radial tree into a process. Skip DFS back-edges for
    /// ranking only; the actual graph and all of its links are preserved.
    func inferredCells() -> [(Int,Int)] {
        let count = diagram.nodes.count
        if diagram.edges.isEmpty {
            let width = min(5,Int(ceil(sqrt(Double(count)))))
            return (0..<count).map { ($0%width,$0/width) }
        }
        let index = Dictionary(uniqueKeysWithValues:diagram.nodes.enumerated().map { ($1.id,$0) })
        var adjacency = [[Int]](repeating:[],count:count), indegree = [Int](repeating:0,count:count)
        for edge in diagram.edges {
            guard let a = index[edge.from], let b = index[edge.to] else { continue }
            adjacency[a].append(b)
            indegree[b] += 1
        }
        var status = [Int](repeating:0,count:count), order = [Int]()
        var forward = [[Int]](repeating:[],count:count)
        func visit(_ i:Int) {
            if status[i] != 0 { return }
            status[i] = 1
            for child in adjacency[i] where status[child] != 1 {
                forward[i].append(child)
                visit(child)
            }
            status[i] = 2
            order.append(i)
        }
        for i in 0..<count where indegree[i] == 0 { visit(i) }
        for i in 0..<count { visit(i) }
        var column = [Int](repeating:0,count:count)
        for i in order.reversed() {
            for child in forward[i] { column[child] = max(column[child],column[i]+1) }
        }
        var rows = [Int](repeating:0,count:count)
        return column.map { c in
            defer { rows[c] += 1 }
            return (c,rows[c])
        }
    }
}
#endif
