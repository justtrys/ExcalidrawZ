#if os(macOS) && CODEX_DESKTOP
import SwiftUI

/// Shared across windows. Only preferences go into defaults. Account-specific
/// catalog entries stay in memory, and are discarded when switching runtimes.
@MainActor
final class CodexConnection: ObservableObject {
    static let shared = CodexConnection()
    private let defaults: UserDefaults
    private var fetch: Task<Void,Never>?
    private var lastAttempt = Date.distantPast
    private var generation = UUID()

    @Published var backend: ChatRuntime {
        didSet {
            guard backend != oldValue else { return }
            invalidate()
            defaults.set(backend.rawValue,forKey:"CodexChat.runtime")
            let prefix = backend.preferencesPrefix
            executable = defaults.string(forKey:prefix + "executable") ?? ""
            model = defaults.string(forKey:prefix + "model") ?? ""
            effort = defaults.string(forKey:prefix + "effort") ?? ""
            direction = defaults.string(forKey:prefix + "direction") ?? ""
            refresh()
        }
    }
    @Published private(set) var executable: String
    @Published private(set) var model: String
    @Published private(set) var effort: String
    @Published var style: CodexStyle {
        didSet { defaults.set(style.rawValue,forKey:"CodexChat.style") }
    }
    @Published var palette: CodexPalette {
        didSet { defaults.set(palette.rawValue,forKey:"CodexChat.palette") }
    }
    @Published var direction: String {
        didSet { defaults.set(direction,forKey:backend.preferencesPrefix + "direction") }
    }
    @Published private(set) var models = [CodexModel]()
    @Published private(set) var version = ""
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published var notice: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let legacy = defaults.object(forKey:"CodexChat.selected") as? Bool ?? true
        let current = ChatRuntime(rawValue:defaults.string(forKey:"CodexChat.runtime") ?? "") ?? (legacy ? .codex : .builtin)
        let prefix = current.preferencesPrefix
        backend = current
        executable = defaults.string(forKey:prefix + "executable") ?? ""
        model = defaults.string(forKey:prefix + "model") ?? ""
        effort = defaults.string(forKey:prefix + "effort") ?? ""
        style = CodexStyle(rawValue:defaults.string(forKey:"CodexChat.style") ?? "") ?? .auto
        palette = CodexPalette(rawValue:defaults.string(forKey:"CodexChat.palette") ?? "") ?? .studio
        direction = defaults.string(forKey:prefix + "direction") ?? ""
    }

    var selected: CodexModel? {
        model.isEmpty ? models.first(where:\.isDefault) : models.first { $0.model == model }
    }
    var label: String {
        if let selected { return selected.displayName }
        if loading { return "正在读取模型" }
        if backend == .works { return models.isEmpty ? "读取模型" : "选择模型" }
        return model.isEmpty ? "默认模型" : model
    }
    var destination: String {
        [backend.title,selected?.providerName].compactMap { $0 }.joined(separator:" · ")
    }
    var runtime: CodexRuntime {
        CodexRuntime(executable:executable,model:selected?.model ?? model,effort:effort,backend:backend)
    }

    func select(_ slug: String) {
        guard slug.isEmpty || models.contains(where:{ $0.model == slug }) else { return }
        model = slug
        defaults.set(slug,forKey:backend.preferencesPrefix + "model")
        notice = nil
        if selected?.efforts.contains(effort) != true { chooseEffort("") }
    }

    func chooseEffort(_ choice: String) {
        guard choice.isEmpty || selected?.efforts.contains(choice) == true else { return }
        effort = choice
        defaults.set(effort,forKey:backend.preferencesPrefix + "effort")
    }

    func changeExecutable(_ path: String) {
        if path != executable {
            invalidate()
            executable = path
            defaults.set(path,forKey:backend.preferencesPrefix + "executable")
            select("")
            chooseEffort("")
        }
        refresh(force:true)
    }

    private func invalidate() {
        generation = UUID()
        fetch?.cancel()
        fetch = nil
        models = []
        loading = false
        version = ""
        notice = nil
        error = nil
        lastAttempt = .distantPast
    }

    func refresh(force: Bool = false) {
        guard backend != .builtin, !loading,
              force || Date().timeIntervalSince(lastAttempt) > (error == nil ? 300 : 20) else { return }
        // The isolated smoke app supplies its own executable during setup.
        if !force && Bundle.main.bundleIdentifier?.hasSuffix(".qa") == true { return }
        let token = UUID(), cli = runtime
        generation = token
        lastAttempt = Date()
        loading = true
        error = nil
        fetch = Task {
            defer { if generation == token { loading = false; fetch = nil } }
            do {
                let result = try await cli.catalog()
                guard generation == token else { return }
                models = result.models
                version = result.version
                notice = nil
                if !model.isEmpty && selected == nil {
                    if backend == .works {
                        // Do not silently route a request to a different Works provider.
                        notice = "原来的滴普 Works 模型已不可用，请在聊天框重新选择。"
                    } else {
                        select("")
                        notice = "之前选择的模型已不在列表中，已切回默认模型。"
                    }
                }
                if !effort.isEmpty && selected?.efforts.contains(effort) != true { chooseEffort("") }
            } catch {
                guard generation == token else { return }
                self.error = error.localizedDescription
            }
        }
    }

    static func effortTitle(_ value: String) -> String {
        ["":"自动","minimal":"最低","low":"低","medium":"中","high":"高","xhigh":"极高",
         "max":"最大","ultra":"超高","persistent":"持续","none":"关闭","off":"关闭"][value] ?? value
    }
}

struct CodexModelMenu: View {
    @ObservedObject var connection: CodexConnection
    let requiresVision: Bool

    private var providers: [String] {
        var seen = Set<String>()
        return connection.models.compactMap(\.providerName).filter { seen.insert($0).inserted }
    }

    private func modelItems(_ items:[CodexModel]) -> some View {
        ForEach(items,id:\.model) { item in
            Button { connection.select(item.model) } label: {
                let selected = item.model == connection.model
                Label(item.displayName + (item.isDefault ? " · 默认" : "") +
                      (item.supportsImages ? "" : " · 仅文本"),systemImage:selected ? "checkmark" :
                        (item.supportsImages ? "photo" : "text.alignleft"))
            }.disabled(requiresVision && !item.supportsImages)
        }
    }

    var body: some View {
        Menu {
            Button { connection.select("") } label: {
                Label("跟随默认模型",systemImage:connection.model.isEmpty ? "checkmark" : "sparkles")
            }.disabled(requiresVision && connection.models.first(where:\.isDefault)?.supportsImages == false)
            Divider()
            if connection.backend == .works {
                ForEach(providers,id:\.self) { name in
                    Section(name) {
                        modelItems(connection.models.filter { $0.providerName == name })
                    }
                }
            } else {
                modelItems(connection.models)
            }
            Divider()
            if !connection.models.isEmpty { Text("带图片图标的模型支持看图") }
            Button(connection.loading ? "正在读取模型…" : "刷新模型列表") { connection.refresh(force:true) }
                .disabled(connection.loading)
        } label: {
            HStack(spacing:4) {
                if connection.loading { ProgressView().controlSize(.mini) }
                Text(connection.label).lineLimit(1).truncationMode(.middle)
                Image(systemName:"chevron.down").font(.system(size:9,weight:.medium))
            }
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize(horizontal:false,vertical:true)
            .help("\(connection.destination) · \(connection.label)" + (connection.selected?.supportsImages == true ? " · 支持图片" : ""))
            .accessibilityLabel("选择模型，\(connection.label)")
    }
}

struct CodexEffortMenu: View {
    @ObservedObject var connection: CodexConnection
    var body: some View {
        if let item = connection.selected, !item.efforts.isEmpty {
            Menu {
                Text("推理强度")
                ForEach([""] + item.efforts,id:\.self) { level in
                    Button {
                        connection.chooseEffort(level)
                    } label: {
                        let title = CodexConnection.effortTitle(level) + (level == item.defaultEffort ? " · 默认" : "")
                        if connection.effort == level { Label(title,systemImage:"checkmark") }
                        else { Text(title) }
                    }
                }
            } label: {
                HStack(spacing:4) {
                    Image(systemName:"gauge.with.dots.needle.50percent")
                    Text(CodexConnection.effortTitle(connection.effort))
                }
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("推理强度").accessibilityLabel("推理强度")
        }
    }
}
#endif
