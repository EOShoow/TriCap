# TriCap 应用对象引用

在目标窗口连按两下 `⌘`，等「Copied」提示后粘贴引用。也可点菜单 **Copy Front Window for Claude**。每条精简引用用一对花括号围住，提示词可直接写在右花括号后的新行。网页用一条 Markdown 标题链接，下一行写出 Agent 需要的窗口 ID、PID、App 标识和来源 Mac。群聊 ID、文件和远端会话等可确认的对象信息附在对应引用中。菜单 **Copy Front Window as JSON** 适合需要完整原始字段的流程。

| App | 引用内容 |
|---|---|
| 微信及内置预览窗口 | Mac 窗口 ID、PID、来源机器。macOS 或微信辅助功能公开标题时附加标题。引用路径全程读取元数据。 |
| 飞书 | 已公开的群 ID、消息 ID、会话或文档链接。辅助功能暴露当前会话名时，可用已授权的 `lark-cli` 搜索，并通过唯一精确匹配补群 ID。 |
| Chrome、Edge、Brave、Safari | 当前标签页网址。辅助功能确认选区属于同一网页时附加所选文字。 |
| 访达、极空间 | 访达当前目录和所选文件路径。极空间附加辅助功能公开的选中项、目录或链接。 |
| Codex、Antigravity | 当前窗口、系统公开的对象链接或文件路径。Codex 聊天链接包含可解析的聊天 ID 时会附加该 ID。 |
| VS Code 兼容编辑器 | 安装 [TriCap Editor Context](../integrations/editor-context) 后附加当前本地文件、工作区及选区行号。Antigravity 独立桌面 App 使用辅助功能。 |
| Monitor VNC | 当前连接的主机、VNC/RDP 类型。Monitor VNC 1.12 可追加确认为同一会话的远端窗口 ID、应用名和标题。 |

已复制飞书的原生消息链接、群 ID 或 Codex 聊天链接时，可用 **Reference Copied Feishu or Codex Link** 转成简洁引用。飞书链接只有分享 token 时适合作跳转引用。联网按群名查找由 `lark-cli` 以当前用户执行，需要 `im:chat:read`。

双击快捷键使用 macOS「输入监控」，菜单可以直接引用。访达与浏览器可以单独授予「自动化」。App 公开的附加字段由「辅助功能」读取，入口在 **Settings → General → Open Accessibility Settings…**。多个窗口的引用在一分钟内按段追加，同一个窗口刷新原条目。

## 远程窗口

Monitor VNC 1.12 从对应的 Linux VNC 会话读取 X11 活动窗口。Windows RDP 需要在当前登录会话启动 Monitor VNC 的窗口助手。远端窗口关闭或会话改变后，再双击 `⌘` 更新引用。

## 验收与回退

`./scripts/test.sh` 覆盖窗口引用 JSON、重复群名与分页、远端会话配对及窗口标题缺失等场景。应用绑定权限后，可用本机无害窗口复核快捷键和菜单结果。App 升级使用自签名时，macOS 可能要求重新授予输入监控或自动化权限。
