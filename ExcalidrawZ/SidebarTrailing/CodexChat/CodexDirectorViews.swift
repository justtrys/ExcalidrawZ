#if os(macOS) && CODEX_DESKTOP
import SwiftUI

struct CodexDirectorWelcome: View {
    let canvas: CodexCanvas?
    let tryExample: () -> Void
    let fill: (String) -> Void
    @ObservedObject private var gallery = CodexGallery.shared

    private let examples = [
        ("arrow.triangle.branch", "说清一个过程", "给新同事讲清楚，为什么缓存命中可以少查一次数据库。"),
        ("rectangle.split.2x1", "看懂两种方案", "两项独立任务分别需要 3 秒和 4 秒。忽略额外开销，用图讲清先后执行和同时开始的区别。"),
        ("square.3.layers.3d", "理清系统关系", "读者端和管理端都能查书，只有管理端可以登记新书。帮我讲清这两个入口共享什么、哪里不同。")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                VStack(alignment:.leading,spacing:7) {
                    Text("这张图想讲清什么？").font(.system(size:22,weight:.bold))
                    Text("说说谁要看、哪里难懂。AI 会提炼主线、安排阅读顺序，和你一起把图改好。")
                        .font(.callout).foregroundStyle(.secondary).lineSpacing(2)
                        .fixedSize(horizontal:false,vertical:true)
                }
                Button(action:tryExample) {
                    VStack(spacing:0) {
                        if let illustration = gallery.directorExample {
                            Image(nsImage:illustration).resizable().scaledToFit()
                                .padding(12).frame(maxWidth:.infinity,maxHeight:186).background(.white)
                        }
                        HStack {
                            Label("试改这张示例图",systemImage:"slider.horizontal.3")
                                .font(.callout.weight(.medium))
                            Spacer()
                            Text("本地").font(.caption).foregroundStyle(.secondary)
                            Image(systemName:"chevron.right").font(.caption.weight(.semibold))
                        }.padding(.horizontal,11).padding(.vertical,9)
                    }.background(.regularMaterial).clipShape(RoundedRectangle(cornerRadius:12))
                        .overlay(RoundedRectangle(cornerRadius:12).stroke(.primary.opacity(0.08)))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(canvas == nil).help("在本机生成示例，可以调整重点和固定节点。不会发送给模型。")
                Text("从一句话开始").font(.headline).padding(.top,3)
                VStack(alignment:.leading,spacing:0) {
                    ForEach(examples.indices,id:\.self) { i in
                        let example = examples[i]
                        Button { fill(example.2) } label: {
                            HStack(alignment:.top,spacing:9) {
                                Image(systemName:example.0).foregroundStyle(CodexStyle.auto.accent)
                                    .frame(width:17,height:17)
                                VStack(alignment:.leading,spacing:4) {
                                    Text(example.1).font(.callout.weight(.medium))
                                    Text(example.2).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                        .fixedSize(horizontal:false,vertical:true)
                                }
                                Spacer(minLength:0)
                                Image(systemName:"arrow.up.left").font(.caption).foregroundStyle(.tertiary)
                            }.padding(.vertical,10).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("填入输入框，编辑后再发送")
                        if i < examples.count-1 { Divider().padding(.leading,26) }
                    }
                }
            }.padding(16).padding(.top,4).frame(maxWidth:.infinity,alignment:.leading)
        }
        .task(id:canvas?.fileID) {
            if let canvas { await gallery.loadDirectorExample(on:canvas) }
        }
    }
}

struct CodexDirectorSummary: View {
    let item: CodexChatSession.Message
    let plan: CodexDirector.Plan
    @State private var expanded = false

    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            Text(verbatim:plan.subtitle).font(.body.weight(.medium)).textSelection(.enabled)
                .fixedSize(horizontal:false,vertical:true)
            Button { expanded.toggle() } label: {
                HStack(spacing:5) {
                    Image(systemName:"scope")
                    Text("重点 · " + plan.emphasis).lineLimit(1)
                    Spacer(minLength:4)
                    Text(item.changes.isEmpty ? "构思" : "改动与构思").fixedSize()
                    Image(systemName:expanded ? "chevron.up" : "chevron.down").font(.caption2.weight(.bold))
                }.font(.caption).foregroundStyle(CodexStyle.auto.accent).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if expanded {
                VStack(alignment:.leading,spacing:7) {
                    ForEach(item.changes,id:\.self) { change in
                        Label(change,systemImage:"arrow.triangle.turn.up.right.diamond")
                    }
                    Text(verbatim:plan.message).textSelection(.enabled)
                    ForEach(plan.sections.indices,id:\.self) { i in
                        let section = plan.sections[i]
                        VStack(alignment:.leading,spacing:2) {
                            Text("\(i+1)  " + section.name).fontWeight(.medium)
                            Text(section.nodes.map(\.label).joined(separator:"  ·  ")).foregroundStyle(.secondary)
                        }
                    }
                }.font(.callout).fixedSize(horizontal:false,vertical:true)
                    .padding(10).frame(maxWidth:.infinity,alignment:.leading)
                    .background(.regularMaterial,in:RoundedRectangle(cornerRadius:10))
            }
        }
    }
}

/// Local editing is deliberately separate from sending a natural-language
/// revision. The preview uses the same native renderer as the final insertion.
struct CodexDirectorEditor: View {
    let item: CodexChatSession.Message
    let plan: CodexDirector.Plan
    let canvas: CodexCanvas
    @ObservedObject var session: CodexChatSession
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var subtitle: String
    @State private var focus: String
    @State private var pinned: Set<String>
    @State private var palette: CodexPalette
    @State private var rendered: NSImage?
    @State private var problem: String?
    @State private var verified: [String] = []

    init(item: CodexChatSession.Message, plan: CodexDirector.Plan, canvas: CodexCanvas, session: CodexChatSession) {
        self.item = item
        self.plan = plan
        self.canvas = canvas
        self.session = session
        _title = State(initialValue:plan.title)
        _subtitle = State(initialValue:plan.subtitle)
        _focus = State(initialValue:plan.focus)
        _pinned = State(initialValue:item.pinned)
        _palette = State(initialValue:item.palette)
        _rendered = State(initialValue:item.preview?.image)
        _verified = State(initialValue:[plan.title,plan.subtitle,plan.focus,item.palette.rawValue])
    }

    private var fingerprint: [String] { [title,subtitle,focus,palette.rawValue] }
    private var changed: Bool { fingerprint != [plan.title,plan.subtitle,plan.focus,item.palette.rawValue] }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("调整第 \(item.revision) 版").font(.title2.bold())
                Spacer()
                Label("本地预览",systemImage:"desktopcomputer").font(.callout).foregroundStyle(.secondary)
            }
            HStack(alignment:.top,spacing:17) {
                VStack(alignment:.leading,spacing:9) {
                    Text("读者的问题").font(.headline)
                    TextField("图要讲清什么？",text:$title,axis:.vertical).lineLimit(1...2)
                    Text("一句话结论").font(.headline)
                    TextField("最希望读者记住什么？",text:$subtitle,axis:.vertical).lineLimit(2...3)
                    ZStack {
                        Color.white
                        if let rendered { Image(nsImage:rendered).resizable().scaledToFit().padding(14) }
                        if problem == nil && verified != fingerprint { ProgressView().controlSize(.small) }
                    }.clipShape(RoundedRectangle(cornerRadius:12))
                    Picker("配色",selection:$palette) {
                        ForEach(CodexPalette.allCases) { palette in Text(palette.title).tag(palette) }
                    }.pickerStyle(.segmented)
                }.textFieldStyle(.roundedBorder)
                VStack(alignment:.leading,spacing:8) {
                    Text("选重点 · 固定内容").font(.headline)
                    Text("点名称更换重点。固定后，AI 不能删除或改写该节点。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Divider()
                    ScrollView {
                        VStack(alignment:.leading,spacing:11) {
                            ForEach(plan.sections.indices,id:\.self) { i in
                                let section = plan.sections[i]
                                Text(section.name).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                ForEach(section.nodes,id:\.id) { node in
                                    HStack(spacing:6) {
                                        Button { focus = node.id } label: {
                                            HStack(spacing:7) {
                                                Image(systemName:focus == node.id ? "largecircle.fill.circle" : "circle")
                                                    .foregroundStyle(focus == node.id ? CodexStyle.auto.accent : Color.secondary)
                                                Text(verbatim:node.label).lineLimit(2).multilineTextAlignment(.leading)
                                                Spacer(minLength:0)
                                            }.contentShape(Rectangle())
                                        }.buttonStyle(.plain).help(node.detail)
                                        Button {
                                            if pinned.contains(node.id) { pinned.remove(node.id) }
                                            else { pinned.insert(node.id) }
                                        } label: {
                                            Image(systemName:pinned.contains(node.id) ? "pin.fill" : "pin")
                                                .frame(width:20,height:20).contentShape(Rectangle())
                                                .foregroundStyle(pinned.contains(node.id) ? CodexStyle.auto.accent : Color.secondary)
                                        }.buttonStyle(.plain).help(pinned.contains(node.id) ? "取消固定" : "固定这个节点的内容")
                                    }
                                }
                            }
                        }.padding(.trailing,5)
                    }
                }.frame(width:214)
            }
            Divider()
            HStack {
                if let problem { Text(problem).font(.callout).foregroundStyle(.orange).lineLimit(2) }
                else { Text("已固定 \(pinned.count) 项 · 保存后画布保持不变").foregroundStyle(.secondary).font(.callout) }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(changed ? "生成新预览" : "完成") {
                    session.refine(item,title:title,subtitle:subtitle,focus:focus,palette:palette,pinned:pinned,canvas:canvas)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(session.busy || problem != nil || verified != fingerprint)
            }
        }.padding(21).frame(width:775,height:528)
        .task(id:fingerprint) {
            let key = fingerprint
            problem = nil
            guard key != verified else { return }
            do {
                try await Task.sleep(nanoseconds:160_000_000)
                var edit = plan
                edit.title = title.trimmingCharacters(in:.whitespacesAndNewlines)
                edit.subtitle = subtitle.trimmingCharacters(in:.whitespacesAndNewlines)
                edit.focus = focus
                let draft = try CodexDirector.compose(edit,context:.init(base:item.reply))
                let image = try await canvas.explainerPreview(draft,palette:palette).image
                try Task.checkCancellation()
                rendered = image
                verified = key
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }
}

struct CodexDirectorComparison: View {
    let previous: CodexChatSession.Message
    let current: CodexChatSession.Message
    @Environment(\.dismiss) private var dismiss
    @State private var selected = 0
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("比较版本").font(.title2.bold())
                Spacer()
                Picker("查看",selection:$selected) {
                    Text("并排").tag(0)
                    Text("第 \(previous.revision) 版").tag(1)
                    Text("第 \(current.revision) 版").tag(2)
                }.pickerStyle(.segmented).labelsHidden().frame(width:250)
            }
            HStack(spacing:12) {
                if selected != 2 { drawing(previous) }
                if selected != 1 { drawing(current) }
            }
            ScrollView {
                Text(current.changes.isEmpty ? "两版的内容与配色相同" : current.changes.joined(separator:"  ·  "))
                    .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    .frame(maxWidth:.infinity,alignment:.leading)
            }.frame(height:48)
            HStack {
                Text("比较生成时的预览，画布上的手动调整不会出现在这里。").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width:850,height:510)
    }
    private func drawing(_ item: CodexChatSession.Message) -> some View {
        VStack(alignment:.leading,spacing:8) {
            Text("第 \(item.revision) 版 · " + (item.reply?.director?.emphasis ?? "")).font(.headline).lineLimit(1)
            if let image = item.preview?.image {
                Image(nsImage:image).resizable().scaledToFit().padding(12)
                    .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
                    .background(.white,in:RoundedRectangle(cornerRadius:12))
            }
        }.frame(maxWidth:.infinity)
    }
}
#endif
