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
        var detail: String? = nil
    }
    struct Edge: Codable, Equatable {
        let from: String
        let to: String
        let label: String
    }
    let message: String
    let nodes: [Node]
    let edges: [Edge]
    var title: String? = nil
    var subtitle: String? = nil
    var layout: CodexStyle? = nil
    var groups: [String]? = nil

    // The director's semantic plan is session state, not part of the portable
    // explainer format or history shared by the other prompt policies.
    var director: CodexDirector.Plan? = nil
    private enum CodingKeys: String, CodingKey {
        case message, nodes, edges, title, subtitle, layout, groups
    }

    static let schema = #"""
    {
      "type":"object", "additionalProperties":false, "required":["message","title","subtitle","layout","groups","nodes","edges"],
      "properties":{
        "message":{"type":"string"},"title":{"type":"string"},"subtitle":{"type":"string"},
        "layout":{"type":"string","enum":["flow","architecture","mind","swimlane","timeline","sketch","paper","experiment","platform","dataflow"]},
        "groups":{"type":"array","items":{"type":"string"}},
        "nodes":{"type":"array","items":{
          "type":"object","additionalProperties":false,
          "required":["id","label","detail","shape","color","column","row"],
          "properties":{
            "id":{"type":"string"},"label":{"type":"string"},"detail":{"type":"string"},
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
              reply.message.count <= 8000, (reply.title?.count ?? 0) <= 100, (reply.subtitle?.count ?? 0) <= 240,
              (reply.groups?.count ?? 0) <= 48, reply.groups?.allSatisfy({ $0.count <= 50 }) != false,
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
                  node.label.count <= 100, (node.detail?.count ?? 0) <= 130 else {
                throw CodexIssue.problem("图中有重复编号或无效节点，请简化图形。")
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

    func skeletons(style: CodexStyle = .auto, palette: CodexPalette = .studio) -> [[String:Any]] {
        palette.apply(to:CodexLayout(diagram:self, style:style).make())
    }
}
#endif
