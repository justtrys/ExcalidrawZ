#if os(macOS) && CODEX_DESKTOP
import Foundation

enum CodexIssue: LocalizedError, Equatable {
    case problem(String)
    var errorDescription: String? {
        switch self { case .problem(let text): return text }
    }
}

/// No model-supplied scripts, files, URLs or commands cross the canvas boundary.
struct CodexDiagram: Codable, Equatable {
    enum Shape: String, Codable, CaseIterable { case rectangle, ellipse, diamond, text }
    enum Tint: String, Codable, CaseIterable {
        case blue, green, violet, orange, pink, gray
        var colors: (ink: String, fill: String) {
            switch self {
            case .blue: return ("#1864ab", "#d0ebff")
            case .green: return ("#087f5b", "#c3fae8")
            case .violet: return ("#5f3dc4", "#e5dbff")
            case .orange: return ("#d9480f", "#ffe8cc")
            case .pink: return ("#a61e4d", "#ffdeeb")
            case .gray: return ("#343a40", "#f1f3f5")
            }
        }
    }
    struct Node: Codable, Equatable {
        let id: String
        let label: String
        let shape: Shape
        let color: Tint
        let column: Int
        let row: Int
    }
    struct Edge: Codable, Equatable {
        let from: String
        let to: String
        let label: String
    }
    let message: String
    let nodes: [Node]
    let edges: [Edge]

    static let schema = #"""
    {
      "type":"object", "additionalProperties":false, "required":["message","nodes","edges"],
      "properties":{
        "message":{"type":"string"},
        "nodes":{"type":"array","items":{
          "type":"object","additionalProperties":false,
          "required":["id","label","shape","color","column","row"],
          "properties":{
            "id":{"type":"string"},"label":{"type":"string"},
            "shape":{"type":"string","enum":["rectangle","ellipse","diamond","text"]},
            "color":{"type":"string","enum":["blue","green","violet","orange","pink","gray"]},
            "column":{"type":"integer"},"row":{"type":"integer"}
          }
        }},
        "edges":{"type":"array","items":{
          "type":"object","additionalProperties":false,"required":["from","to","label"],
          "properties":{"from":{"type":"string"},"to":{"type":"string"},"label":{"type":"string"}}
        }}
      }
    }
    """#

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= 128_000, let reply = try? JSONDecoder().decode(Self.self, from: data),
              reply.message.count <= 8000,
              !reply.nodes.isEmpty || !reply.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              reply.nodes.count <= 48, reply.edges.count <= 72 else {
            throw CodexIssue.problem("未收到有效回复。请简化描述后重试。")
        }
        var ids = Set<String>()
        for node in reply.nodes {
            guard !node.id.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  node.id.count <= 64, ids.insert(node.id).inserted,
                  (0..<48).contains(node.column), (0..<48).contains(node.row),
                  !node.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  node.label.count <= 100 else {
                throw CodexIssue.problem("图中有重复编号或无效节点，请让 Codex 简化图形。")
            }
        }
        for edge in reply.edges {
            guard ids.contains(edge.from), ids.contains(edge.to), edge.from != edge.to,
                  edge.label.count <= 36 else {
                throw CodexIssue.problem("连线的起点、终点或标签无效，请重新生成。")
            }
        }
        return reply
    }

    /// Compact empty grid tracks and resolve colliding model placements locally.
    /// IDs from the model are only lookup keys, never live Excalidraw IDs.
    func skeletons() -> [[String: Any]] {
        let cols = Array(Set(nodes.map(\.column))).sorted()
        let rows = Array(Set(nodes.map(\.row))).sorted()
        var occupied = Set<Int>()
        let width = 210, height = 112
        let dx = 330, dy = 208
        var items = [[String: Any]]()
        var positions = [String: (x: Int, y: Int, id: String)]()
        for (index,node) in nodes.enumerated() {
            let col = cols.firstIndex(of: node.column) ?? 0
            var row = rows.firstIndex(of: node.row) ?? 0
            while !occupied.insert(row * 64 + col).inserted { row += 1 }
            let x = col * dx, y = row * dy
            let id = "n\(index)"
            positions[node.id] = (x,y,id)
            let palette = node.color.colors
            let isText = node.shape == .text
            let fontSize = node.label.count > 20 ? 16 : 19
            var item: [String: Any] = [
                "id": id, "type": node.shape.rawValue, "x": x, "y": y,
                "width": width, "height": height, "roughness": 1, "strokeWidth": 2,
                "strokeColor": palette.ink, "fillStyle": "solid"
            ]
            let label: [String: Any] = ["text": node.label, "fontFamily": 2, "fontSize": fontSize,
                                        "textAlign": "center", "verticalAlign": "middle", "strokeColor": palette.ink]
            if isText {
                item.merge(label) { _, new in new }
                item["y"] = y + (height - fontSize) / 2
                item["height"] = nil
            } else {
                item["backgroundColor"] = palette.fill
                item["label"] = label
                if node.shape == .rectangle { item["roundness"] = ["type":3] }
            }
            items.append(item)
        }
        for edge in edges {
            guard let a = positions[edge.from], let b = positions[edge.to] else { continue }
            let sx = (b.x - a.x).signum(), sy = (b.y - a.y).signum()
            let ax = a.x + width/2, ay = a.y + height/2
            let bx = b.x + width/2, by = b.y + height/2
            let spanX = abs(b.x - a.x), spanY = abs(b.y - a.y)
            let horizontal = sy == 0 || (spanX == dx && (spanY > dy || cols.count >= rows.count))
            var points: [[Int]]
            if spanX > dx && spanY > dy {
                // Both axes span intervening cells. Turn in the gaps so
                // the line never goes through an intermediate node.
                let laneX = ax + sx*dx/2, laneY = by - sy*dy/2
                points = [[ax+sx*(width/2+6),ay],[laneX,ay],[laneX,laneY],
                          [bx,laneY],[bx,by-sy*(height/2+6)]]
            } else if horizontal && spanX > dx && sy == 0 {
                let lane = ay - dy/2
                points = [[ax,ay-height/2-6],[ax,lane],[bx,lane],[bx,by-height/2-6]]
            } else if !horizontal && spanY > dy && sx == 0 {
                let lane = ax + dx/2
                points = [[ax+width/2+6,ay],[lane,ay],[lane,by],[bx+width/2+6,by]]
            } else if horizontal {
                points = [[ax+sx*(width/2+6),ay],[bx-sx*(width/2+6),by]]
                if sy != 0 {
                    let lane = ax + sx*dx/2
                    points.insert(contentsOf:[[lane,ay],[lane,by]], at:1)
                }
            } else {
                points = [[ax,ay+sy*(height/2+6)],[bx,by-sy*(height/2+6)]]
                if sx != 0 {
                    let lane = ay + sy*dy/2
                    points.insert(contentsOf:[[ax,lane],[bx,lane]], at:1)
                }
            }
            let x = points[0][0], y = points[0][1]
            var arrow: [String: Any] = [
                "type":"arrow", "x":x, "y":y, "start":["id":a.id], "end":["id":b.id],
                "points":points.map { [$0[0]-x,$0[1]-y] },
                "strokeColor":"#495057", "strokeWidth":2, "roughness":0,
                "endArrowhead":"arrow", "roundness":["type":2]
            ]
            if !edge.label.isEmpty {
                arrow["label"] = ["text":edge.label, "fontSize":15, "fontFamily":2] as [String:Any]
            }
            items.append(arrow)
        }
        return items
    }
}
#endif
