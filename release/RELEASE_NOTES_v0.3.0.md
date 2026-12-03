# TriCap v0.3.0 源码发布

- 双击 `⌘` 可复制前台窗口引用。微信与其他 App 的窗口引用走 macOS 元数据查询。应用公开的数据可补充窗口标题、浏览器当前网址、访达所选文件路径或当前会话链接。
- 飞书和 Codex 支持将已复制的链接转为结构化引用。飞书也可通过具备 `im:chat:read` 授权的本机 `lark-cli`，按当前可识别的群名唯一匹配 `chat_id`。
- Monitor VNC 1.12 可向引用提供当前远端会话的窗口信息。Windows RDP 需要在该会话启动窗口助手。兼容编辑器可通过 TriCap Editor Context 提供当前文件和选区行号。
- 增加可选的 OneDrive 文件快照引用与只读读取工具。上传限用户选择并确认的文件，读取时核对文件版本和 SHA-256。
- 同一应用内有重叠窗口时，选窗以 macOS 窗口层级为准。

从源码构建使用 `./scripts/build-app.sh release`。项目配置的最低系统版本为 macOS 14.0。本次构建验证在 Apple Silicon 上完成。GitHub 提供该标签的源码归档，公证安装包待完成 Developer ID 签名与 Apple 公证后发布。

[窗口和应用对象引用说明](https://github.com/EOShoow/TriCap/blob/v0.3.0/docs/window-object-references-2026-12-03.md)
