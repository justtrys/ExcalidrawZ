#if os(macOS) && CODEX_DESKTOP
import Foundation

/// A single flowchart, kept separate from the model's structured graph.
/// Parsing the envelope never runs the diagram or changes the active file.
struct CodexMermaid {
    let summary: String
    let source: String

    init?(_ text: String) {
        guard text.utf8.count <= 128_000, text.count <= 8000,
              text.localizedCaseInsensitiveContains("flowchart") || text.localizedCaseInsensitiveContains("graph") else { return nil }
        let lines = text.split(omittingEmptySubsequences:false, whereSeparator:\.isNewline)
        let trimmed = lines.map { $0.trimmingCharacters(in:.whitespaces) }
        let fences = trimmed.indices.filter { trimmed[$0].hasPrefix("~~~") || trimmed[$0].hasPrefix("```") }
        if fences.isEmpty {
            summary = ""
            source = lines.joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines)
        } else {
            guard fences.count == 2 else { return nil }
            let first = fences[0], last = fences[1]
            let fence = String(trimmed[first].prefix(3))
            let language = trimmed[first].dropFirst(3).trimmingCharacters(in:.whitespaces).lowercased()
            guard ["", "mermaid"].contains(language), trimmed[last] == fence else { return nil }
            summary = (lines[..<first] + lines[(last+1)...]).joined(separator:"\n")
                .trimmingCharacters(in:.whitespacesAndNewlines)
            source = lines[(first+1)..<last].joined(separator:"\n")
                .trimmingCharacters(in:.whitespacesAndNewlines)
        }
        guard let header = source.split(separator:"\n").map({ $0.trimmingCharacters(in:.whitespaces) })
                .first(where:{ !$0.isEmpty && !$0.hasPrefix("%%") }),
              header.range(of:#"(?i)^(?:flowchart|graph)\s+(?:BT|TB|TD|LR|RL)(?:\s|;|$)"#,
                           options:.regularExpression) != nil else { return nil }
    }

    /// Only passive flowchart syntax reaches the bundled renderer. Keep line
    /// breaks for sizing, strip formatting tags and reject active content.
    func definition() throws -> String {
        let clean = source
            .replacingOccurrences(of:#"(?i)</?(?:b|strong|i|em|u)>"#,with:"",options:.regularExpression)
            .replacingOccurrences(of:#"(?i)<br\s*/?>"#,with:"<br/>",options:.regularExpression)
        let passive = clean.replacingOccurrences(of:"<br/>",with:"")
        let forbidden = [
            #"%%\s*\{|@\s*\{|@import|\\|\bclick\s+"#,                 // configuration, media, callbacks
            #"\b(?:javascript|data|file|https?)\s*:|\burl\s*\("#,    // external resources
            #"<(?![-=.])|&(?:lt|gt|#\w+);|#(?:lt|gt|0*60|0*62);"#  // HTML, except reverse arrows
        ]
        guard !forbidden.contains(where:{ passive.range(of:$0,options:[.regularExpression,.caseInsensitive]) != nil }) else {
            throw CodexIssue.problem("图中含有链接、指令或不支持的标签。请移除后再预览。")
        }
        return clean
    }
}
#endif
