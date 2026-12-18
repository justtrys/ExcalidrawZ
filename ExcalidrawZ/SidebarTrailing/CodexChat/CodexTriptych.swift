#if os(macOS) && CODEX_DESKTOP
import Foundation

extension CodexLayout {
    private struct Cell {
        var column: Int
        var row: Int
    }
    private struct Caption {
        let title: [String]
        let detail: [String]
        var height: Int { title.count*26 + detail.count*21 + (detail.isEmpty ? 0 : 6) }
    }

    /// The middle panel contains two stages, unless the graph only supplies
    /// three distinct columns. Never manufacture missing steps or relationships.
    private func tracks() -> [Cell] {
        let nodes = diagram.nodes
        let xs = Set(nodes.map(\.column)).sorted()
        let ys = Set(nodes.map(\.row)).sorted()
        var cells = nodes.map { node in
            Cell(column:xs.firstIndex(of:node.column)!,row:ys.firstIndex(of:node.row)!)
        }
        if !(3...4).contains(xs.count) || Set(cells.map { $0.column*64+$0.row }).count != cells.count {
            cells = inferredCells().map { Cell(column:$0.0,row:$0.1) }
        }
        let ranks = Set(cells.map(\.column)).sorted()
        if !(3...4).contains(ranks.count) {
            // A linear process or a radial tree needs to be folded to fit.
            let order = cells.indices.sorted {
                (cells[$0].column,cells[$0].row) < (cells[$1].column,cells[$1].row)
            }
            let width = nodes.count < 7 ? 3 : 4
            let depth = (nodes.count+width-1)/width
            for (index,i) in order.enumerated() {
                let column = index*width/nodes.count
                cells[i] = Cell(column:column,row:index - (column*nodes.count+width-1)/width)
                if ranks.count == nodes.count && depth > 1 {
                    cells[i] = Cell(column:index/depth,row:(index/depth).isMultiple(of:2) ? index%depth : depth-1-index%depth)
                }
            }
        }
        // Keep shared rows aligned. Compact a sparse grid or numbered rows
        // across the whole graph that would otherwise leave large empty panels.
        let counts = Dictionary(grouping:cells.indices,by:{ cells[$0].column })
        let depth = counts.values.map(\.count).max() ?? 1
        if (cells.map(\.row).max() ?? 0) >= depth+1 {
            for indices in counts.values {
                let order = indices.sorted { cells[$0].row < cells[$1].row }
                for (rank,i) in order.enumerated() {
                    cells[i].row = order.count == 1 ? depth/2 : rank*(depth-1)/(order.count-1)
                }
            }
        }
        return cells
    }

    private var academic: Bool { style == .paper || style == .experiment }
    private var sectionColors: [Tint] {
        switch style {
        case .paper: [.blue,.violet,.green]
        case .experiment: [.gray,.blue,.orange]
        case .platform: [.blue,.violet,.green]
        default: [.green,.blue,.orange]
        }
    }
    private var sectionNames: [String] {
        let isNative = diagram.layout?.isTriptych == true
        let names = (diagram.groups ?? []).map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }
        if isNative && names.count == 3 && !names.contains("") { return names }
        switch style {
        case .paper: return ["输入与表征","方法与机制","任务与输出"]
        case .experiment: return ["研究条件","操作与测量","评估与分析"]
        case .platform: return ["入口与来源","处理与执行","输出与服务"]
        default: return ["数据源","接入与加工","数据消费"]
        }
    }

    func triptych() -> [Item] {
        if diagram.nodes.count < 3 { return CodexLayout(diagram:diagram,style:.flow).make() }
        let cells = tracks()
        let columns = (cells.map(\.column).max() ?? 0)+1
        let rows = (cells.map(\.row).max() ?? 0)+1
        let colors = sectionColors
        let groups = sectionNames
        let pad = 22
        let wide = diagram.edges.contains { $0.label.count > 5 }
        let gap = wide ? 154 : 114
        let innerGap = wide ? 142 : 96
        let w = style == .paper ? 334 : 306
        let sizes = columns == 4 ? [w,w,w,w] : [w,w+70,w]
        let left = sizes[0]+pad*2
        let middle = sizes.dropFirst().dropLast().reduce(0,+)+pad*2 + (columns == 4 ? innerGap : 0)
        let starts = [0,left+gap-2*pad,left+middle+2*gap-4*pad]
        let widths = [left,middle,left]
        let full = starts[2]+left
        let groupLines = groups.enumerated().map { i, title in
            Self.lines(title,units:(widths[i]-92)*2/23)
        }
        let band = 66 + max(0,(groupLines.map(\.count).max() ?? 1)-1)*28
        let captions = diagram.nodes.enumerated().map { index,node in
            let w = sizes[cells[index].column] - (style == .paper ? 114 : 92)
            return Caption(title:Self.lines(node.label,units:w*2/21),detail:Self.lines(node.detail ?? "",units:w/8))
        }
        var heights = [Int](repeating:style == .paper ? 118 : academic ? 96 : 100,count:rows)
        for (i,cap) in captions.enumerated() {
            let h = cap.height + 29
            heights[cells[i].row] = max(heights[cells[i].row],h+h%2)
        }
        let lane = wide ? 98 : 64
        var rowY = [Int](), cursor = band + 28
        for h in heights {
            rowY.append(cursor+h/2)
            cursor += h + lane
        }
        let panelHeight = cursor-lane+28
        var boxes = [Box]()
        for (i,node) in diagram.nodes.enumerated() {
            let c = cells[i].column, r = cells[i].row
            let stage = c == 0 ? 0 : c == columns-1 ? 2 : 1
            let x = starts[stage]+pad + (c == 2 && columns == 4 ? sizes[1]+innerGap : 0)
            boxes.append(Box(node:node,key:"n\(i)",x:x+sizes[c]/2,y:rowY[r],
                             w:sizes[c],h:heights[r],tone:colors[stage],depth:r))
        }
        let index = Dictionary(uniqueKeysWithValues:boxes.enumerated().map { ($1.node.id,$0) })
        var arrows = [Item]()
        var router = CodexRouter(boxes:boxes,style:style)
        var hasCross = false
        // Allocate the straight tracks before routing secondary dependencies.
        let paths = diagram.edges.sorted { a,b in
            let lhs = index[a.from].map { cells[$0].row } != index[a.to].map { cells[$0].row }
            let rhs = index[b.from].map { cells[$0].row } != index[b.to].map { cells[$0].row }
            return !lhs && rhs
        }
        for edge in paths {
            guard let i = index[edge.from], let j = index[edge.to] else { continue }
            let cross = cells[i].row != cells[j].row
            let tint = cross ? Self.ink(.gray).strong : Self.ink(boxes[j].tone).strong
            let normalized = edge.label.trimmingCharacters(in:.whitespacesAndNewlines)
            let redundant = [boxes[i].node.label,boxes[j].node.label].contains(normalized)
            let link = redundant ? CodexDiagram.Edge(from:edge.from,to:edge.to,label:"") : edge
            var arrow = router.arrow(link,from:boxes[i],to:boxes[j],ink:tint)
            if cross { arrow["strokeStyle"] = "dashed"; hasCross = true }
            arrows.append(arrow)
        }
        var parts = triptychTitle(width:full,hasCross:hasCross)
        for p in 0...2 {
            let ink = Self.ink(colors[p])
            let x = starts[p], w = widths[p], group = "panel\(p)"
            let name = groupLines[p].joined(separator:"\n")
            let labelY = (band-groupLines[p].count*28)/2
            let base = academic ? "#ffffff" : ink.wash
            var panel = rect(x,0,w,panelHeight,fill:base,stroke:academic ? ink.light : "transparent",group:group)
            panel["roundness"] = nil
            if style == .paper {
                panel["strokeColor"] = p == 1 ? ink.strong : "transparent"
                panel["strokeStyle"] = "dashed"
                panel["roundness"] = ["type":3,"value":12]
                panel["backgroundColor"] = p == 1 ? ink.wash : "#ffffff"
            }
            parts.append(panel)
            switch style {
            case .paper, .experiment:
                parts.append(text(["(a)","(b)","(c)"][p],x+19,band/2-16,43,25,ink.strong,group:group))
                parts.append(text(name,x+66,labelY,w-83,23,ink.dark,group:group))
                parts.append(line(x+pad,band-3,w-pad*2,0,ink.strong,group:group))
            case .platform:
                let tone = p == 1 ? "#182942" : ink.dark
                parts.append(square(x,0,w,band,fill:tone,group:group))
                parts.append(text("0\(p+1)",x+21,band/2-13,40,21,ink.light,group:group))
                parts.append(line(x+63,band/2-11,0,22,ink.strong,group:group))
                parts.append(text(name,x+82,labelY,w-96,23,"#ffffff",group:group))
            default:
                parts.append(square(x,0,w,5,fill:ink.strong,group:group))
                parts.append(square(x+pad,band/2-13,36,36,fill:ink.strong,group:group))
                parts.append(text("0\(p+1)",x+pad,band/2-6,36,18,"#ffffff",center:true,group:group))
                parts.append(text(name,x+72,labelY+5,w-90,23,ink.dark,group:group))
            }
            // Group two adjacent transformations into one unit of reading.
            for r in 0..<rows {
                let y = rowY[r]-heights[r]/2
                if style == .experiment && r.isMultiple(of:2) {
                    parts.append(square(x+2,y-15,w-4,heights[r]+30,fill:ink.wash,group:group))
                } else if style == .paper && p != 1 && r > 0 {
                    parts.append(line(x+pad,y-lane/2,w-pad*2,0,ink.light,group:group))
                } else if p == 1 && style == .dataflow && columns == 4 {
                    var row = rect(x+10,y-12,w-20,heights[r]+24,fill:ink.light,stroke:"transparent",group:group)
                    row["roundness"] = ["type":3,"value":10]
                    parts.append(row)
                }
            }
        }
        for (i,box) in boxes.enumerated() {
            let cap = captions[i], group = "card" + box.key, ink = Self.ink(box.tone)
            let l = box.left, t = box.top
            let outer = cells[i].column == 0 || cells[i].column == columns-1
            let outline = style == .platform ? ink.light :
                (style == .experiment || (style == .paper && outer)) ? "transparent" : ink.strong
            let fill = style == .experiment ? (box.depth.isMultiple(of:2) ? ink.wash : "#ffffff") : "#ffffff"
            var card = rect(l,t,box.w,box.h,fill:fill,stroke:outline,group:group)
            card["roundness"] = ["type":3,"value":style == .paper ? 11 : 6]
            card["id"] = box.key
            card["strokeWidth"] = style == .platform ? 2 : 1
            parts.append(card)
            if style == .paper {
                parts += methodMark(for:box.node,at:l+12,y:box.y-34,ink:ink,group:group)
            } else if style == .experiment && cells[i].column == 0 {
                let mark = box.depth == 0 && diagram.layout == .experiment ? "B" : String(format:"%02d",box.depth)
                var disc = rect(l+13,box.y-22,44,44,fill:box.depth == 0 ? ink.dark : ink.light,stroke:"transparent",group:group)
                disc["type"] = "ellipse"; disc["roundness"] = nil
                parts.append(disc)
                parts.append(text(mark,l+13,box.y-12,44,19,box.depth == 0 ? "#ffffff" : ink.dark,center:true,group:group))
            } else {
                parts += glyph(for:box.node,at:l+16,y:box.y-21,ink:ink,group:group)
            }
            let inset = style == .paper ? 98 : 74
            let x = l+inset, y = box.y-cap.height/2
            parts.append(text(cap.title.joined(separator:"\n"),x,y,box.w-inset-9,21,ink.dark,group:group))
            if !cap.detail.isEmpty {
                parts.append(text(cap.detail.joined(separator:"\n"),x,y+cap.title.count*26+6,
                                  box.w-inset-9,16,"#516079",group:group))
            }
        }
        return parts + arrows
    }

    private func triptychTitle(width:Int,hasCross:Bool) -> [Item] {
        let group = "heading"
        let title = Self.lines(diagram.title ?? "",units:(width-(hasCross ? 345 : 10))/18)
        let subtitle = Self.lines(diagram.subtitle ?? "",units:(width-22)/10)
        guard !title.isEmpty || !subtitle.isEmpty else { return [] }
        let y = -(title.count*46+subtitle.count*25+31)
        var items = [Item]()
        if !title.isEmpty {
            items.append(text(title.joined(separator:"\n"),0,y,width-(hasCross ? 325 : 0),36,"#182942",group:group))
            if hasCross {
                for i in 0...1 {
                    let x = width-303 + i*152
                    let color = i == 0 ? Self.ink(sectionColors[1]).strong : Self.ink(.gray).strong
                    var stroke = line(x,y+22,40,0,color,group:group)
                    if i == 1 { stroke["strokeStyle"] = "dashed" }
                    items.append(stroke)
                    items.append(text(i == 0 ? "主路径" : "跨行依赖",x+53,y+11,95,17,"#516079",group:group))
                }
            }
        }
        if !subtitle.isEmpty {
            items.append(text(subtitle.joined(separator:"\n"),1,y+title.count*46+5,width-5,18,"#516079",group:group))
        }
        return items
    }

    func square(_ x:Int,_ y:Int,_ w:Int,_ h:Int,fill:String,group:String) -> Item {
        var shape = rect(x,y,w,h,fill:fill,stroke:"transparent",group:group)
        shape["roundness"] = nil
        return shape
    }
}
#endif
