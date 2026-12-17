# ExcalidrawZ Codex

这个 macOS 分支基于上游 `v2.5.1`，在右侧 **AI 聊天** 里增加独立的 **Codex** 入口。原来的内置 AI 仍使用原来的服务和授权流程。Codex 入口使用本机 CLI 已有的登录状态，不需要 ExcalidrawZ 账号。界面和操作说明见 [使用说明](GettingStarted.txt)。

## 使用边界

- 齿轮中可以自动查找或手动选择可信的 Codex CLI，设置模型及推理强度。检测登录会执行 `codex --version` 和 `codex login status`。如果没有登录，在终端中运行 `codex login`。实测 CLI 版本为 0.177.4。
- 每次发送会调用 `codex exec`，需要联网，会使用当前 Codex 账号的额度。应用不读取登录令牌，不需要粘贴 API Key。运行目录是私有临时目录，参数包含 `--ephemeral`、`--ignore-user-config` 和 `--sandbox read-only`。启动时关闭 Shell、插件、应用连接、Hooks、多智能体和网络搜索。用户配置里的自定义提供商与 MCP 服务不会沿用。
- 通过标准输入发送当前请求和最多六轮对话。仅在主动勾选 **选区** 时附上所选图形的文字、位置、尺寸、颜色和连线关系，最多 80 个元素、16 KB。文件及图片不会整份发送。受保护或禁止 AI 访问的文件不能附加选区。对话保存在窗口内存中，切换文件或新建对话会清空。
- 支持普通问答、矩形、椭圆、菱形、文本和带标签的箭头。每张图最多 48 个节点、72 条线。结构化响应经过校验，由本机编辑器创建可编辑对象并生成预览。模型没有直接写画布的接口。复杂布局可能仍需手工调整。
- **插入画布** 将图放在现有内容右侧。**替换上一版** 只替换本轮对话上一次插入、未另行修改且没有外部绑定的整组图形。操作可以一步撤销。**另存为** 仅导出当前预览。

## 在本机构建

在仓库根目录运行下列命令。已验证的环境为 Apple Silicon、macOS 26.2、Swift 6.3.1 和 Command Line Tools。应用最低部署目标为 macOS 15。构建使用系统自带的 `/usr/bin/python3`，不需要安装 Python 第三方包。

准备签名完整的原版 ExcalidrawZ **2.5.1**。默认读取 `/Applications/ExcalidrawZ.app`。在其他目录时，请给 `EXCALIDRAWZ_251` 设置原版 .app 的绝对路径。首次构建需联网从 GitHub 下载锁定的依赖。

```sh
/usr/bin/python3 CodexBuild/fetch.py
bash CodexBuild/compile.sh
bash CodexBuild/package.sh
```

- `fetch.py` 读取 Xcode 项目中的 `Package.resolved`，按照提交版本取回源代码，并验证 MSAL 和 xcstrings-tool 的二进制包校验值。
- `prepare.py` 在 `.build/native` 中准备 SwiftPM 的临时源码及依赖，生成 Core Data 声明和本地化代码。编译时使用 `CODEX_DESKTOP`。上游 Xcode 默认配置保持原样。
- `bundle.py` 先验证原版签名和版本，从中取用相匹配的 Web 编辑器、编译后的资源目录、模型和本地化资源。主程序从本分支源码编译，原版程序和服务密钥不会复制。仓库中没有签名证书、登录文件及原版应用资源包。
- 2.5.1 的编辑器在文件和图片就绪后会等待下一次动画帧，WebKit 在窗口不可见时可能暂停该回调。打包时只在副本的这处等待逻辑增加隐藏窗口检查，避免已载入的文件卡在超时状态。原版应用的资源保持原样。
- `package.sh` 生成本机架构的 `.build/ExcalidrawZ-Codex-2.5.1-arm64.dmg` 和 SHA-256 校验文件，校验镜像后只读挂载并检查签名、程序内容及 Applications 链接。

独立版本使用 ad hoc 签名，未做 Apple 公证。它使用单独的 Bundle ID 和 `~/Library/Application Support/ExcalidrawZ Codex` 资料库。原版文件请用“打开”直接打开，或先导出为 `.excalidraw`。未配置原版的 iCloud、商店、自动更新、在线协作及第三方云服务凭据，不包含 Quick Look 扩展。本地编辑器端口为 18487，可选 MCP 服务的默认端口为 18490。使用 Codex 侧栏不需要开启 MCP。

## 测试

```sh
# CLI 参数、对话、异常、取消与图形校验，离线运行
bash CodexBuild/Tests/run.sh

# 真实的 SwiftUI 应用和 WebKit 画布，使用固定的模拟回复
bash CodexBuild/Tests/run.sh --canvas

# 同一流程，向已登录的 Codex 发送两条示例请求，会使用额度
bash CodexBuild/Tests/run.sh --canvas --live
```

画布测试需要先完成依赖下载，在本机桌面前台运行。测试构建使用单独的应用标识与资料库。先退出正在使用 18487 端口的 Codex 版本，保留测试窗口可见，等待两次启动自行退出。报告、侧栏截图和可编辑样例保存在 `.build/QA`。仅测试版本包含自动操作，打包脚本会检查目标文件列表。构建和测试共用临时源码目录，请按顺序运行。
