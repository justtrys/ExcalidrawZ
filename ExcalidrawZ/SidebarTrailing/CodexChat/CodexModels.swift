#if os(macOS) && CODEX_DESKTOP
import Darwin
import Foundation

/// Parsed from the selected runtime's model/list response. The execution slug
/// can differ from the catalog ID, and supported efforts vary by account.
struct CodexModel: Identifiable, Equatable, Sendable, Decodable {
    let id: String
    let model: String
    let displayName: String
    let providerName: String?
    let isDefault: Bool
    let hidden: Bool
    let inputs: [String]
    let efforts: [String]
    let defaultEffort: String?
    var supportsImages: Bool { inputs.contains("image") }

    private struct Effort: Decodable { let reasoningEffort: String }
    private enum CodingKeys: String, CodingKey {
        case id, model, displayName, providerName, isDefault, hidden, inputModalities
        case supportedReasoningEfforts, defaultReasoningEffort
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? id
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? model
        providerName = try c.decodeIfPresent(String.self,forKey:.providerName)
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
        isDefault = try c.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
        inputs = try c.decodeIfPresent([String].self, forKey: .inputModalities) ?? ["text","image"]
        defaultEffort = try c.decodeIfPresent(String.self, forKey: .defaultReasoningEffort)
        let options = try c.decodeIfPresent([Effort].self, forKey: .supportedReasoningEfforts) ?? []
        efforts = options.map(\.reasoningEffort).filter(CodexRuntime.isValidEffort)
    }
}

extension CodexRuntime {
    struct Catalog: Sendable {
        var version: String
        var models: [CodexModel]
    }

    static func isValidEffort(_ s: String) -> Bool {
        !s.isEmpty && s.utf8.count <= 32 && s.utf8.allSatisfy { (97...122).contains($0) || $0 == 95 }
    }

    static func isValidModel(_ s: String) -> Bool {
        !s.isEmpty && s.count <= 128 && !s.hasPrefix("-") &&
            s.allSatisfy { $0.isLetter || $0.isNumber || "-._:/".contains($0) }
    }

    private struct Page: Decodable {
        let data: [CodexModel]
        let nextCursor: String?
    }

    /// A short-lived local app server is used for discovery only. No HTTP
    /// listener, thread, turn, account token request or shell command is needed.
    func catalog() async throws -> Catalog {
        if backend == .works { return try await worksCatalog() }
        let activity = ProcessInfo.processInfo.beginActivity(options:.userInitiatedAllowingIdleSystemSleep,
                                                           reason:"ExcalidrawZ Codex model list")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let version = try await check()
        let cli = try resolve()
        try Task.checkCancellation()
        let folder = try Self.makeWorkDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let process = Self.makeProcess(executable: cli, folder: folder)
        let input = Pipe(), output = Pipe()
        process.arguments = ["app-server", "--listen", "stdio://"] + Self.toolRestrictions +
            ["-c","model_provider=\"openai\""]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let reader = output.fileHandleForReading
        let writer = input.fileHandleForWriting
        guard fcntl(reader.fileDescriptor, F_SETFL, O_NONBLOCK) >= 0,
              fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) >= 0 else {
            throw CodexIssue.problem("无法打开 Codex 的模型列表通道。")
        }
        do { try process.run() }
        catch { throw CodexIssue.problem("无法启动 Codex，请检查 CLI 路径。") }
        defer {
            try? writer.close()
            Self.terminate(process)
            try? reader.close()
        }

        let failed = CodexIssue.problem("无法获取模型列表，请检查网络、登录状态和 Codex CLI 版本。")
        let deadline = ProcessInfo.processInfo.systemUptime + 22
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 32_768)

        func send(_ method: String, _ id: Int?, _ params: [String: Any]) throws {
            var message: [String: Any] = ["method":method, "params":params]
            if let id { message["id"] = id }
            var bytes = try JSONSerialization.data(withJSONObject:message)
            bytes.append(10)
            do { try writer.write(contentsOf:bytes) } catch { throw failed }
        }
        func result(_ id: Int) async throws -> Data {
            while ProcessInfo.processInfo.systemUptime < deadline {
                try Task.checkCancellation()
                while let end = buffer.firstIndex(of:10) {
                    let line = Data(buffer[..<end])
                    buffer.removeSubrange(...end)
                    guard let message = try? JSONSerialization.jsonObject(with:line) as? [String:Any],
                          message["id"] as? Int == id else { continue }
                    guard let value = message["result"] as? [String:Any] else { throw failed }
                    return try JSONSerialization.data(withJSONObject:value)
                }
                let count = Darwin.read(reader.fileDescriptor, &chunk, chunk.count)
                if count > 0 {
                    guard buffer.count + count <= 4_000_000 else { throw failed }
                    buffer.append(contentsOf:chunk.prefix(count))
                } else if count < 0 && (errno == EAGAIN || errno == EINTR) {
                    try await Task.sleep(nanoseconds:40_000_000)
                } else {
                    throw failed
                }
            }
            throw CodexIssue.problem("模型列表加载超时。可以重试，或先使用运行时默认模型。")
        }
        // CLI integration tests run as an unbundled executable.
        let clientVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        try send("initialize",1,["clientInfo":["name":"excalidrawz_codex","title":"ExcalidrawZ Codex","version":clientVersion]])
        _ = try await result(1)
        try send("initialized",nil,[:])
        var params: [String:Any] = ["limit":100,"includeHidden":false]
        var models = [CodexModel]()
        var cursors = Set<String>(), seen = Set<String>()
        for id in 2...21 {
            try send("model/list",id,params)
            let data = try await result(id)
            guard let page = try? JSONDecoder().decode(Page.self,from:data) else { throw failed }
            for item in page.data where !item.hidden && item.inputs.contains("text") &&
                Self.isValidModel(item.model) && seen.insert(item.model).inserted {
                models.append(item)
            }
            guard let next = page.nextCursor, !next.isEmpty else {
                guard !models.isEmpty else { throw CodexIssue.problem("当前账号没有返回可选模型。") }
                return Catalog(version:version,models:models)
            }
            guard next.utf8.count < 2_048, cursors.insert(next).inserted else { throw failed }
            params["cursor"] = next
        }
        throw failed
    }
}
#endif
