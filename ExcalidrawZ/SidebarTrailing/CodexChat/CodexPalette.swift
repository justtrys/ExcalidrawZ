#if os(macOS) && CODEX_DESKTOP
import Foundation

/// Preserve semantic roles while changing the drawing's colors. This transform
/// only touches style properties; a literal hex color in a label is user text.
enum CodexPalette: String, CaseIterable, Identifiable, Sendable {
    case studio, lagoon, clay, monochrome
    var id: String { rawValue }
    var title: String {
        switch self {
        case .studio: "清透彩色"
        case .lagoon: "湖畔青绿"
        case .clay: "暖陶暮色"
        case .monochrome: "黑白打印"
        }
    }
    var symbol: String {
        switch self {
        case .studio: "paintpalette"
        case .lagoon: "water.waves"
        case .clay: "sunset"
        case .monochrome: "printer"
        }
    }
    private typealias Ink = CodexLayout.Ink
    private var roles: [Ink] {
        // Entry / action, peer, success, decision, exception, neutral.
        switch self {
        case .studio: return CodexLayout.accents.map(CodexLayout.ink)
        case .lagoon: return [
            Ink("#177488","#D5F3F4","#EFFAFA","#134F61"),
            Ink("#436096","#E1EBFD","#F1F5FE","#213F72"),
            Ink("#277B59","#D6F2DF","#EEFAF1","#154F3D"),
            Ink("#A6771D","#FBEDBE","#FFFAE9","#6F500B"),
            Ink("#BD5468","#FBE1E7","#FFF3F5","#88394A"),
            Ink("#637F80","#DFECEC","#F2F7F7","#344F54")
        ]
        case .clay: return [
            Ink("#B95936","#FCE1D2","#FFF4EC","#76321D"),
            Ink("#8A4A6B","#F7DBEA","#FFF1F7","#60314A"),
            Ink("#52734D","#E1EED4","#F4F9EC","#344D2D"),
            Ink("#B37721","#FFEAB9","#FFFAE9","#714405"),
            Ink("#AD3946","#FCD8DB","#FFF2F2","#761D2D"),
            Ink("#876E5B","#EEE7DD","#FAF7F3","#51433B")
        ]
        case .monochrome: return [
            Ink("#252525","#E6E6E6","#F8F8F8","#151515"),
            Ink("#424242","#F2F2F2","#FCFCFC","#202020"),
            Ink("#353535","#EAEAEA","#F7F7F7","#111111"),
            Ink("#252525","#D6D6D6","#F1F1F1","#151515"),
            Ink("#414141","#E5E5E5","#F6F6F6","#131313"),
            Ink("#565656","#FAFAFA","#FFFFFF","#222222")
        ]
        }
    }
    var samples: [String] { roles.prefix(3).map(\.strong) }

    func apply(to drawing: [CodexLayout.Item]) -> [CodexLayout.Item] {
        guard self != .studio else { return drawing }
        let colors = roles
        var table = [String:String]()
        for (original,theme) in zip(CodexPalette.studio.roles,colors) {
            table[original.strong] = theme.strong
            table[original.light] = theme.light
            table[original.wash] = theme.wash
            table[original.dark] = theme.dark
        }
        for key in ["#4265D8","#0E8C7B","#C57822"] { table[key] = colors[0].strong }
        for key in ["#263B69","#182942"] { table[key] = colors[0].dark }
        for key in ["#546780","#516079","#514A41","#576A84"] { table[key] = colors[5].dark }
        func paint(_ item:CodexLayout.Item) -> CodexLayout.Item {
            var result = item
            for property in ["strokeColor","backgroundColor"] {
                if let old = item[property] as? String, let new = table[old] { result[property] = new }
            }
            if let label = item["label"] as? CodexLayout.Item { result["label"] = paint(label) }
            return result
        }
        return drawing.map(paint)
    }
}
#endif
