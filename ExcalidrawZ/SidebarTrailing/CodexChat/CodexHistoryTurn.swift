#if os(macOS) && CODEX_DESKTOP
import CryptoKit
import Foundation

/// Allowlist for disk. Do not make the live Message, selection, attachments,
/// errors or preview Codable. A version can always render from its local plan.
struct CodexHistoryTurn: Codable {
    let id: UUID
    let prompt: String
    let model: String
    let route: String
    let template: String
    let style: CodexStyle
    let palette: String
    let local: Bool
    let omittedAttachments: Bool
    let reply: CodexDiagram?
    let mermaid: Bool
    let director: CodexDirector.Plan?
    let board: UUID
    let revision: Int
    let parent: UUID?
    let pinned: Set<String>
    let changes: [String]
    let placement: Placement?
    let replacedBy: UUID?
    let resumed: Bool
    let searchText: String

    var promptTitle: String? {
        guard let text = prompt.split(whereSeparator:\.isNewline).first?.trimmingCharacters(in:.whitespaces),
              !text.isEmpty else { return nil }
        return String(text.prefix(44))
    }

    var defaultTitle: String {
        for candidate in [director?.title, reply?.title, promptTitle, reply?.message] {
            if let line = candidate?.split(whereSeparator:\.isNewline).first?.trimmingCharacters(in:.whitespaces),
               !line.isEmpty { return String(line.prefix(44)) }
        }
        return CodexTemplate(saved:template).title
    }

    /// Only keep identities and a digest. The actual edit guard contains the
    /// entire selected scene, so it must be reconstructed on explicit update.
    struct Placement: Codable, Equatable {
        let ids: [String]
        let digest: Data
        let roles: [String:String]

        init?(stamp: String, roles: [String:String]) {
            guard let rows = try? JSONSerialization.jsonObject(with:Data(stamp.utf8)) as? [[Any]],
                  !rows.isEmpty, rows.count <= 512 else { return nil }
            let ids = rows.compactMap { $0.first as? String }
            guard Set(ids).count == rows.count, Set(roles.values).isSubset(of:Set(ids)),
                  let data = try? JSONSerialization.data(withJSONObject:rows,options:[.sortedKeys]) else { return nil }
            self.ids = ids
            self.roles = roles
            digest = Data(SHA256.hash(data:data))
        }

        var locator: String? {
            guard let data = try? JSONEncoder().encode(ids.map { [$0] }) else { return nil }
            return String(decoding:data,as:UTF8.self)
        }
    }
}

#if !CODEX_RUNTIME_TEST
extension CodexHistoryTurn {
    @MainActor
    init(_ item: CodexChatSession.Message) {
        id = item.id
        prompt = item.prompt
        model = item.model
        route = item.route
        template = item.template.id
        style = item.style
        palette = item.palette.rawValue
        local = item.local
        omittedAttachments = item.omittedAttachments || !item.images.isEmpty || item.reference != nil
        director = item.reply?.director
        reply = director == nil ? item.reply : nil
        mermaid = item.mermaid != nil
        board = item.directorBoard
        revision = item.revision
        parent = item.directorParent
        pinned = item.pinned
        changes = item.changes
        placement = item.savedPlacement ?? item.inserted.flatMap { Placement(stamp:$0,roles:item.placedRoles) }
        replacedBy = item.replacedBy
        resumed = item.resumed
        if let graph = item.reply {
            var terms = [graph.message,graph.title ?? "",graph.subtitle ?? ""]
            terms += graph.nodes.flatMap { [$0.label, $0.detail ?? ""] }
            terms += graph.edges.map(\.label)
            terms += graph.groups ?? []
            terms += graph.director?.sections.map(\.name) ?? []
            searchText = (terms + item.changes).joined(separator:"\n")
        } else { searchText = "" }
    }

    /// Revalidate portable plans and rebuild director layouts in parent order.
    /// A restored message never reconnects its original selection or reference.
    @MainActor
    static func restore(_ turns: [Self]) throws -> [CodexChatSession.Message] {
        var prior = [UUID:CodexChatSession.Message]()
        var items = [CodexChatSession.Message]()
        for turn in turns {
            let template = CodexTemplate(saved:turn.template)
            let parent = turn.parent.flatMap { prior[$0] }
            guard template.id == turn.template, let palette = CodexPalette(rawValue:turn.palette),
                  prior[turn.id] == nil, (0...turns.count).contains(turn.revision),
                  turn.parent == nil || (parent?.directorBoard == turn.board && parent?.reply?.director != nil)
            else { throw CodexHistoryStore.damaged }
            var graph = turn.reply
            if let plan = turn.director {
                guard template == .director, turn.pinned.isSubset(of:Set(plan.items.map(\.id))) else {
                    throw CodexHistoryStore.damaged
                }
                graph = try CodexDirector.compose(plan,context:.init(base:parent?.reply))
            } else if let reply = turn.reply, !reply.nodes.isEmpty {
                graph = try CodexDiagram.decode(JSONEncoder().encode(reply))
            }
            var message = CodexChatSession.Message(
                id:turn.id,prompt:turn.prompt,model:turn.model,route:turn.route,images:[],reference:nil,
                withSnapshot:false,template:template,style:turn.style,palette:palette,reply:graph,local:turn.local,
                placedRoles:turn.placement?.roles ?? [:],replacedBy:turn.replacedBy,directorParent:turn.parent,
                resumed:turn.resumed,directorBoard:turn.board,revision:turn.revision,pinned:turn.pinned,
                changes:turn.changes,restored:true,omittedAttachments:turn.omittedAttachments,savedPlacement:turn.placement)
            if turn.mermaid, let text = graph?.message { message.mermaid = CodexMermaid(text) }
            if graph == nil { message.issue = "上次未完成回复，可重新编辑后发送。" }
            prior[turn.id] = message
            items.append(message)
        }
        for turn in turns {
            if let id = turn.replacedBy {
                guard let next = prior[id], next.directorBoard == turn.board, next.savedPlacement != nil else {
                    throw CodexHistoryStore.damaged
                }
            }
        }
        return items
    }
}
#endif
#endif
