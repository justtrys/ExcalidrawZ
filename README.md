<div align="center" style="display:flex;flex-direction:column;">
  <a href="https://excalidraw.com">
    <img src="./ExcalidrawZ/Assets.xcassets/AppIcon-macOS.imageset/ExcalidrawZ Icon 26-iOS-Default-83.5x83.5@3x.png?raw=true" alt="ExcalidrawZ logo" />
  </a>
  <h3>A native Excalidraw client for macOS, iPadOS, and iOS. Powered by SwiftUI.</h3>
</div>

## Codex sidebar for macOS

**ExcalidrawZ Codex 2.7.6** 基于上游 2.5.1。打开右侧星光按钮，在侧栏齿轮或「设置 → AI」选择 Codex CLI、滴普 Works 或内置 AI。前两种运行时使用各自的登录与模型配置，输入框内可选择模型和推理强度。

**对话历史默认在本机保存。** Codex 和滴普 Works 会按画稿自动保存对话与图稿版本，重开即可继续。需要临时聊天时，关闭聊天栏的「本机保存」开关。已有历史保留，临时消息不会补存。回看历史不会自动发送给模型。[使用说明和保存范围](CodexBuild/README.md#276-对话历史)

**AI 绘图导演** 告诉 AI「给谁讲清楚什么」，它会提炼主线、组织布局并突出关键节点。你可以对比不同版本，在原图上更新，保存后再引用整张图继续修改。点「试改这张示例图」可离线体验。[查看操作方法](CodexBuild/README.md#274-ai-绘图导演) · [可编辑示例](CodexBuild/DirectorExample.excalidraw)

点聊天栏顶部的「空白模板」即可原文直发。应用不附加示例、绘图偏好、历史或输出格式要求。点击输入框下方的眼睛可预览实际发送的文字和附件。如需可编辑图形，在模板菜单选「空白绘图」，只附加绘图格式要求。

2.7.3 修复了「空白绘图」遇到 Mermaid 流程图时只显示代码的问题。聊天中可预览并插入可编辑图形。要沿用旧回复，退出旧版前先复制完整的 Mermaid 代码，再在新版「空白绘图」中粘贴，点「本地预览 Mermaid」即可离线转换。

可以粘贴截图、拖入图片或框选后引用。风格库含 10 种布局和 4 套配色。新增的三段式模板涵盖论文方法、消融实验、企业架构和数据湖仓，可直接套用自己的主题或选区。换风格在本机完成。确认后可新增图形，或替换所引用的原图。未提交的预览不会写入画布。

2.7.1 优化了大型关联存储的切换速度，按需读取展开的目录。首页与搜索共用后台索引，画布只推送发生变化的选区 ID，AI 欢迎页直接使用预生成的缩略图。

[快速上手](CodexBuild/GettingStarted.txt) · [十张可编辑样例和提示词](CodexBuild/Examples/README.md) · [构建、测试和限制](CodexBuild/README.md)

Build **ExcalidrawZ Codex** with the [local build scripts](CodexBuild/README.md). The App Store and upstream release links below refer to the original application.

![GitHub](https://img.shields.io/github/license/chocoford/ExcalidrawZ) [![Twitter](https://img.shields.io/twitter/url/https/twitter.com/cloudposse.svg?style=social&label=Follow%20%40Chocoford)](https://x.com/Chocoford_) [![Discord](https://img.shields.io/discord/944160092914319361)](https://discord.gg/aCv6w4HxDg)

<a href="https://www.chocoford.com/donation" target="_blank"><img src="https://github.com/chocoford/chocoford/blob/main/public/Donation%20Button.png?raw=true" alt="Donation to Chocoford" style="height: 60px !important;"></a>

[Excalidraw](https://github.com/excalidraw/excalidraw) is an excellent drawing tool. ExcalidrawZ keeps the familiar Excalidraw canvas, then adds native file management, iCloud sync, history, export, AI assistance, MCP integration, and Apple-platform interaction details around it.

## Download

[![Download Link - App Store](assets/README/Download_on_the_App_Store_Badge_US-UK.svg)](https://apps.apple.com/app/excalidrawz/id6636493997)

**Non-App Store version**

1. Download the latest `.dmg` from [Releases](https://github.com/chocoford/ExcalidrawZ/releases).
2. Open the `.dmg` and drag ExcalidrawZ into Applications.

## Preview

![App overview](assets/README/ExcalidrawZ%20-%20Overview.png)

## Features

### Native File Management

ExcalidrawZ manages drawings as real app documents instead of loose browser downloads.

- Organize drawings with groups and custom file sorting.
- Work with ExcalidrawZ library files, local folders, and temporary external files.
- Open and edit `.excalidraw`, `.excalidraw.png`, and `.excalidraw.svg` files directly.
- Sync app-managed files across macOS, iPadOS, and iOS with iCloud.
- Keep file history checkpoints so important changes can be reviewed and restored.

### File History

ExcalidrawZ records checkpoints for app-managed drawings, so you can review earlier versions and restore important work when needed.

![File History](assets/README/File%20History.gif)

### Excalidraw Editing, Native Controls

The canvas remains compatible with Excalidraw while the surrounding app is built for Apple platforms.

- Customize toolbar tool order; number shortcuts follow your configured order.
- Use Apple Pencil on iPad, including familiar undo and redo gestures.
- Use mouse and trackpad scroll and zoom gestures on iPad and iPhone.
- Import PDFs and convert Mermaid diagrams into editable Excalidraw content.

### Collaboration

Use Excalidraw collaboration when you want to draw with others.

![Collaboration](assets/README/ExcalidrawZ%20-%20Collaboration.gif)

### AI Drawing Assistant

ExcalidrawZ includes an AI assistant designed for canvas work.

- Ask AI to read, create, and revise drawings.
- Attach images and let AI use visual context when needed.
- Use proposal previews before applying AI-generated content to the real canvas.
- Control whether each file is visible to AI.
- Use AI from compact iPhone toolbars, iPad floating panels, or the macOS inspector.

![ai_chat](./assets/README/ai_chat.gif)

### MCP Services

ExcalidrawZ can expose the current app as an MCP server for compatible AI clients.

- Basic mode provides the familiar `excalidraw-mcp` drawing workflow.
- Optimized mode adds deeper ExcalidrawZ integration for current-file editing, file navigation, history, canvas inspection, export, library workflows, and math tools.
- Connect local MCP clients through the app-hosted HTTP endpoint.

![MCP](./assets/README/MCP.gif)

### Math and Diagram Tools

ExcalidrawZ includes richer tools for technical drawings and study notes.

- Insert LaTeX-rendered formulas.
- Render function graphs with configurable axes and styles.
- Use reusable math templates and AI-assisted formula generation.
- Edit inserted math images later from the canvas.

![Math&Diagram](./assets/README/Math&Diagram.gif)

### Locked Files and AI Visibility

For sensitive drawings, ExcalidrawZ adds protection around both storage and AI access.

- Lock files with local authentication.
- Encrypt locked files and their checkpoints.
- Use a Recovery Key for fallback access.
- Keep locked content hidden from AI; AI can work through proposal canvases instead.
- Use encrypted backups as an additional recovery path.

![file_lock](./assets/README/file_lock.gif)

### Share, Export, and Backup

ExcalidrawZ supports common export and sharing workflows.

- Export images, editable Excalidraw files, and PDF.
- Preserve editability when exporting `.excalidraw.png` and `.excalidraw.svg`.
- Share through clipboard, files, and the system share sheet.
- Archive app-managed files for backup.

![Export editable image](assets/README/Export%20editable%20image.gif)

## Supported Formats

ExcalidrawZ can open, import, edit, or export common Excalidraw-related formats:

- `.excalidraw`
- `.excalidraw.png`
- `.excalidraw.svg`
- PDF import and export
- image export

## Contact

Welcome to my [Discord server](https://discord.gg/aCv6w4HxDg) to share suggestions or report issues for ExcalidrawZ.

## Development Guide

- The Excalidraw core used by ExcalidrawZ is also open-source. You can find it [here](https://github.com/chocoford/excalidraw/tree/ExcalidrawZ-core).

### Signing configuration

Create `Config/Overrides.xcconfig` relative to the repository root, alongside `Config/Project.xcconfig`:

```xcconfig
DEVELOPMENT_TEAM = YOUR_TEAM_ID
ICLOUD_CONTAINER = iCloud.com.yourname.ExcalidrawZ
APP_GROUP_IDENTIFIER = group.com.yourname.ExcalidrawZ
```

Replace these example values with identifiers registered to your Apple Developer team. The shared configuration leaves `DEVELOPMENT_TEAM` empty; set your team in the local overrides. The app and QuickLook extension must use the same App Group. All targets, including the extension and tests, inherit the team from `Config/Project.xcconfig`, which includes your local overrides. These overrides apply to all build configurations.

### Runtime configuration

Create `Config/Secrets.plist` relative to the repository root. The project already references this file and includes it in both app targets' resources. The app's configuration loader stops with `Unable to load Secrets.plist` if the file is missing or invalid.

For local drawing development, this minimal configuration is sufficient:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>COLLAB_URL</key>
    <string>https://example.com</string>
</dict>
</plist>
```

`COLLAB_URL` must be a valid absolute URL. The example URL is a placeholder for local drawing work; to test collaboration, replace it with the URL of your deployed collaboration-enabled Excalidraw web client.

Optional string keys are `ONEDRIVE_CLIENT_ID`, `GOOGLE_DRIVE_MACOS_CLIENT_ID`, and `GOOGLE_DRIVE_IOS_CLIENT_ID`. Configure your own OAuth client IDs when developing the corresponding integrations.

`Config/Overrides.xcconfig` and `Config/Secrets.plist` are ignored by Git and should stay local.
