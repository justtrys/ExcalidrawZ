#if os(macOS) && CODEX_DESKTOP
import Foundation

enum ChatRuntime: String, CaseIterable, Identifiable, Sendable {
    case codex, works, builtin
    var id: String { rawValue }
    // Keep the original keys for existing installations and older builds.
    var preferencesPrefix: String { self == .codex ? "CodexChat." : "CodexChat." + rawValue + "." }
    var title: String {
        switch self {
        case .codex: "Codex"
        case .works: "滴普 Works"
        case .builtin: "内置 AI"
        }
    }
}

/// Uses the selected Works application's DSH services and desktop catalog.
/// There is no HTTP proxy, credential export, or dependency on a separate CLI.
extension CodexRuntime {
    /// Recent turns are shared only within the same runtime and provider.
    var conversationScope: String {
        guard backend == .works else { return backend.rawValue }
        return backend.rawValue + "/" + model.prefix { $0 != "/" }
    }

    struct WorksRequest: Encodable {
        let operation: String
        let model: String
        let effort: String
        let prompt: String?
        let schema: String?
        let imageCount: Int

        init(runtime: CodexRuntime, prompt: String?, imageCount: Int, template: CodexTemplate) {
            if prompt == nil { operation = "catalog" }
            else {
                switch template {
                case .blank: operation = "verbatim"
                case .drawing: operation = "drawing"
                case .director: operation = "director"
                case .explainer: operation = "explainer"
                case .styled: operation = "generate"
                }
            }
            model = runtime.model
            effort = runtime.effort
            self.prompt = prompt
            self.imageCount = imageCount
            schema = prompt != nil && template != .blank
                ? (template == .director ? CodexDirector.schema : CodexDiagram.schema) : nil
        }
    }
    private struct WorksResponse: Decodable { var models: [CodexModel] }

    func worksBundle() throws -> Bundle {
        let candidates = executable.isEmpty ? ["/Applications/滴普Works.app","~/Applications/滴普Works.app"] : [executable]
        for path in candidates {
            let expanded = (path as NSString).expandingTildeInPath
            guard expanded.hasPrefix("/"), let app = Bundle(path:expanded),
                  app.bundleIdentifier == "com.deepexi.deepexiworks",
                  let exe = app.executableURL, exe.lastPathComponent == "DeepexiWorks",
                  FileManager.default.isExecutableFile(atPath:exe.path),
                  let root = app.resourceURL,
                  FileManager.default.fileExists(atPath:root.appendingPathComponent("dsh/node_modules/@deepseek-ai/dsh-llm/lib/index.js").path) else { continue }
            return app
        }
        throw CodexIssue.problem("未找到中文版「滴普Works.app」。请在设置中选择带有 DSH 的滴普 Works 应用。")
    }

    func worksCatalog() async throws -> Catalog {
        let app = try worksBundle()
        let version = app.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""
        let data = try await worksRequest(app:app,prompt:nil,images:[])
        guard let entries = try? JSONDecoder().decode(WorksResponse.self,from:data).models,
              !entries.isEmpty, entries.count <= 2000,
              entries.allSatisfy({ Self.isValidModel($0.model) && $0.model.contains("/") && $0.inputs.contains("text") && !$0.hidden }) else {
            throw CodexIssue.problem("滴普 Works 没有返回可用模型，请在滴普 Works 登录并刷新模型。")
        }
        return Catalog(version:"滴普 Works "+version,models:entries)
    }

    func generateWithWorks(prompt:String,images:[Data],template:CodexTemplate,
                           directing:CodexDirector.Context = .init()) async throws -> CodexDiagram {
        guard !model.isEmpty else { throw CodexIssue.problem("请等待滴普 Works 加载模型后再发送。") }
        let data = try await worksRequest(app:worksBundle(),prompt:prompt,images:images,template:template)
        return try Self.response(data,template:template,directing:directing)
    }

    private func worksRequest(app:Bundle,prompt:String?,images:[Data],template:CodexTemplate = .styled(.auto)) async throws -> Data {
        try Task.checkCancellation()
        guard let executableURL = app.executableURL,
              let bridge = Bundle.main.url(forResource:"WorksBridge",withExtension:"cjs") else {
            throw CodexIssue.problem("没有找到滴普 Works 连接组件，请重新安装完整应用。")
        }
        let activity = ProcessInfo.processInfo.beginActivity(options:.userInitiatedAllowingIdleSystemSleep,
                                                           reason:"ExcalidrawZ Works request")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let fm = FileManager.default
        let folder = try Self.makeWorkDirectory()
        defer { try? fm.removeItem(at:folder) }
        for (i,image) in images.enumerated() {
            try Task.checkCancellation()
            try image.write(to:folder.appendingPathComponent("reference-\(i+1).png"),options:.withoutOverwriting)
        }
        let request = WorksRequest(runtime:self,prompt:prompt,imageCount:images.count,template:template)
        let input = folder.appendingPathComponent("input")
        try JSONEncoder().encode(request).write(to:input,options:.withoutOverwriting)
        let handle = try FileHandle(forReadingFrom:input)
        defer { try? handle.close() }
        try fm.removeItem(at:input)
        let process = Self.makeProcess(executable:executableURL,folder:folder)
        var env = process.environment ?? [:]
        env["CODEX_HOME"] = nil
        env["ELECTRON_RUN_AS_NODE"] = "1"
        env["DSH_HOME"] = folder.path
        env["XDG_CACHE_HOME"] = folder.path
        env["TMPDIR"] = folder.path
        process.environment = env
        process.arguments = [bridge.path]
        process.standardInput = handle
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() }
        catch { throw CodexIssue.problem("无法启动滴普 Works 的模型服务，请检查应用位置。") }
        let deadline = ProcessInfo.processInfo.systemUptime + (prompt == nil ? 25 : 240)
        do {
            while process.isRunning {
                if ProcessInfo.processInfo.systemUptime > deadline { throw CodexIssue.problem("滴普 Works 响应超时，请重试或更换模型。") }
                try await Task.sleep(nanoseconds:100_000_000)
            }
            try Task.checkCancellation()
        } catch {
            Self.terminate(process)
            throw error
        }
        let result = folder.appendingPathComponent("result.json")
        guard process.terminationStatus == 0,
              let size = try? result.resourceValues(forKeys:[.fileSizeKey]).fileSize,
              size > 0, size <= (prompt == nil ? 1_048_576 : 128_000) else {
            if template == .blank && process.terminationStatus == 26 {
                throw CodexIssue.problem("滴普 Works 没有返回有效的文字回复，请重试。")
            }
            throw Self.worksError(process.terminationStatus)
        }
        return try Data(contentsOf:result)
    }

    static func worksError(_ status:Int32) -> CodexIssue {
        switch status {
        case 21: .problem("滴普 Works 的登录或模型授权不可用。请在滴普 Works 中确认登录和提供方设置，再刷新列表。")
        case 22: .problem("滴普 Works 模型或推理强度已变更。请刷新模型后重新选择。")
        case 23: .problem("滴普 Works 无法处理附件。请改用支持图片的模型或减少图片。")
        case 24: .problem("滴普 Works 当前模型的请求频率或可用额度受限。")
        case 25: .problem("输入或生成的图太长，请缩短内容或分步绘制。")
        case 26: .problem("模型没有返回完整绘图数据，请重试或切换模型。")
        case 27: .problem("滴普 Works 请求失败，请检查网络及所选提供方的可用性。")
        case 28: .problem("未发现兼容的 HTTPS 提供方，请检查滴普 Works 中的模型配置。")
        default: .problem("滴普 Works 运行时不可用，请检查应用版本与桌面模型配置。")
        }
    }
}
#endif
