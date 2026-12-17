#if os(macOS) && CODEX_DESKTOP
import SwiftUI
import AppKit

struct CodexSettings: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var runtime: CodexRuntime
    @State private var status = ""
    @State private var success = false
    @State private var checking = false
    @State private var checkTask: Task<Void,Never>?

    var body: some View {
        VStack(alignment:.leading, spacing:16) {
            Label("Codex 运行时", systemImage:"terminal")
                .font(.title2.bold())
            Text("使用这台 Mac 上的 Codex CLI 和它的登录状态。无需登录 ExcalidrawZ。")
                .foregroundStyle(.secondary)
            VStack(alignment:.leading,spacing:6) {
                Text("可执行文件").fontWeight(.medium)
                HStack {
                    TextField("自动查找 codex", text:$runtime.executable)
                    Button("选择…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = false
                        panel.allowsMultipleSelection = false
                        panel.showsHiddenFiles = true
                        if panel.runModal() == .OK, let url = panel.url { runtime.executable = url.path }
                    }
                }
                Text((try? runtime.resolve().path) ?? "未找到 CLI，请选择可信的 codex 可执行文件。")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            HStack(spacing:16) {
                VStack(alignment:.leading,spacing:6) {
                    Text("模型").fontWeight(.medium)
                    TextField("使用 Codex 默认模型",text:$runtime.model)
                }
                VStack(alignment:.leading,spacing:6) {
                    Text("推理强度").fontWeight(.medium)
                    Picker("推理强度",selection:$runtime.effort) {
                        Text("默认").tag("")
                        Text("低").tag("low")
                        Text("中").tag("medium")
                        Text("高").tag("high")
                        Text("极高").tag("xhigh")
                    }.labelsHidden().frame(width:112)
                }
            }
            HStack {
                Button("检测登录") {
                    checking = true
                    checkTask = Task {
                        defer { checking = false }
                        do {
                            let version = try await runtime.check()
                            success = true
                            status = "已登录 · \(version)"
                        } catch {
                            success = false
                            status = error.localizedDescription
                        }
                    }
                }.disabled(checking)
                if checking { ProgressView().controlSize(.small) }
                else if !status.isEmpty {
                    Text(status).font(.callout).foregroundStyle(success ? Color.green : Color.orange)
                        .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                }
            }
            Divider()
            Text("发送时会把消息、最近的对话和你主动附加的选区文字与布局交给 Codex，使用 Codex 账号的额度。关闭应用或切换文件后清空当前对话。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Button("恢复默认") { runtime = CodexRuntime() }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width:465)
        .textFieldStyle(.roundedBorder)
        .onChange(of:runtime) { _,_ in checkTask?.cancel(); status = "" }
        .onDisappear { checkTask?.cancel() }
    }
}
#endif
