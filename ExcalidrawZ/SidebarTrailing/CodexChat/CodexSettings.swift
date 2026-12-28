#if os(macOS) && CODEX_DESKTOP
import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct CodexSettingsEntry: View {
    @ObservedObject private var connection = CodexConnection.shared
    @State private var presented = false

    var body: some View {
        HStack {
            Label("聊天运行时",systemImage:"terminal")
            Spacer()
            Text(connection.backend.title).foregroundStyle(.secondary)
            Button("配置…") { presented = true }
        }.padding(.horizontal,20).padding(.vertical,12)
            .sheet(isPresented:$presented) { CodexSettings() }
    }
}

struct CodexSettings: View {
    var session: CodexChatSession? = nil
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var connection = CodexConnection.shared
    @State private var manualPath = ""
    @State private var showManual = false
    private var works: Bool { connection.backend == .works }
    private var path: String {
        if works { return (try? connection.runtime.worksBundle().bundlePath) ?? "未找到中文版滴普 Works。" }
        return (try? connection.runtime.resolve().path) ?? "未找到可用的 Codex CLI。"
    }

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Label("聊天运行时",systemImage:"slider.horizontal.3").font(.title2.bold())
                Spacer()
                Picker("运行时",selection:$connection.backend) {
                    ForEach(ChatRuntime.allCases) { option in
                        Text(option == .codex ? "Codex CLI" : option.title).tag(option)
                    }
                }.labelsHidden().pickerStyle(.segmented).frame(width:292)
            }
            Divider()
            if connection.backend != .builtin {
                Text(works ? "使用中文版滴普 Works 的登录和模型配置。发送时，文字与所附图片交给所选模型的提供方。请在滴普 Works 中管理授权和额度。" :
                         "使用本机 Codex 的登录状态和额度。模型与推理强度可直接在聊天框中切换。")
                    .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                VStack(alignment:.leading,spacing:9) {
                    HStack {
                        Text(works ? "滴普 Works" : "Codex CLI").fontWeight(.semibold)
                        Spacer()
                        Button("自动查找") { showManual = false; connection.changeExecutable("") }
                        if !works {
                            Button("输入路径…") {
                                manualPath = connection.executable
                                showManual.toggle()
                            }
                        }
                        Button(works ? "选择应用…" : "选择文件…") { choose() }
                    }
                    if showManual && !works {
                        HStack {
                            TextField("可信 codex 的绝对路径",text:$manualPath).textFieldStyle(.roundedBorder)
                            Button("应用并检测") {
                                connection.changeExecutable(manualPath.trimmingCharacters(in:.whitespacesAndNewlines))
                                showManual = false
                            }
                        }
                    }
                    Text(path)
                        .font(.callout).textSelection(.enabled).foregroundStyle(.secondary)
                        .lineLimit(2).truncationMode(.middle)
                    HStack(spacing:8) {
                        if connection.loading {
                            ProgressView().controlSize(.small)
                            Text("正在检查登录状态和可用模型…")
                        } else if let error = connection.error {
                            Text(error).foregroundStyle(.orange).textSelection(.enabled)
                        } else if !connection.models.isEmpty {
                            Label("\(connection.version) · \(connection.models.count) 个模型 · \(connection.models.filter(\.supportsImages).count) 个支持图片",
                                  systemImage:"checkmark.circle.fill").foregroundStyle(.green)
                        }
                        Spacer()
                        Button("刷新模型") { connection.refresh(force:true) }.disabled(connection.loading)
                    }.font(.callout).fixedSize(horizontal:false,vertical:true)
                }
                Divider()
                VStack(alignment:.leading,spacing:8) {
                    HStack {
                        Text("绘图偏好").fontWeight(.semibold)
                        Spacer()
                        Text("\(connection.direction.count) / 600").font(.caption).foregroundStyle(.secondary)
                    }
                    TextField("例如，使用简体中文，主路径从左到右。每组最多 4 个节点，保留关键接口名。",
                              text:$connection.direction,axis:.vertical)
                        .textFieldStyle(.roundedBorder).lineLimit(3...5)
                        .onChange(of:connection.direction) { _,text in
                            if text.count > 600 { connection.direction = String(text.prefix(600)) }
                        }
                    Text("绘图偏好按运行时保存，用于技术讲解、自动风格和图形模板。空白模板与空白绘图不发送偏好或历史。图片和选区只在你附加时发送。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
            } else {
                Text("使用 ExcalidrawZ 自带的 AI 聊天，其登录、购买和版本限制保持不变。可随时在这里切回其他运行时。")
                    .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            HStack {
                if connection.backend != .builtin {
                    Button("恢复默认") {
                        showManual = false
                        if let session { session.choose(.styled(.auto)) }
                        else { connection.template = .styled(.auto) }
                        connection.palette = .studio
                        connection.direction = ""
                        connection.select("")
                        connection.chooseEffort("")
                        connection.changeExecutable("")
                    }
                }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:552).task { connection.refresh() }
            .onChange(of:connection.backend) { _,_ in showManual = false; manualPath = "" }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.message = works ? "请选择可信的中文版滴普 Works 应用。" : "请选择可信的 Codex 可执行文件。应用会运行它来读取可用模型。"
        if works { panel.allowedContentTypes = [.applicationBundle] }
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            showManual = false
            connection.changeExecutable(url.path)
        }
    }
}
#endif
