# OneDrive 文件引用与 Mini 读取

更新：2026-11-24。目标：用户在 Air 选中文件后取得 OneDrive 文件链接，Mini 用自己的授权读取并校验同一份内容。

## 迁移判断

| 方式 | 适用对象 | 本轮选择 |
| --- | --- | --- |
| 整个活跃项目目录迁入 OneDrive | 不适合同时包含 `.git`、构建缓存、运行状态和并行 agent 写入的目录 | 保留原位；既定双机计划以 Mini 为主 |
| 单独资料目录长期放 OneDrive | 需要持续维护同一份云端文稿的 PDF、PPT、Word 等资料 | 后续可按具体资料目录单独评估 |
| 专用引用区 | 本次要交给 Mini 阅读的已保存文件 | 本轮采用；只上传用户选择的文件快照 |

本机 TriCap 的 `.build` 约 1.06 GiB，源码约 4 MiB；整目录迁移会把生成缓存一起纳入同步。
这只是本项目的当前占用，不能直接代表其他项目。迁入路径还可能影响构建、运行入口和双机单主约定。

“临时引用”指按需生成快照，不代表链接自动过期。云端对象保留，直至用户明确清理；原文件后续变更需重新引用。

## 本轮任务契约

- 目标：Air 生成私有网页链接和文件对象引用；Mini 经只读工具返回 SHA-256 已核对的本地文件。
- 硬约束：原目录不迁移；保护已有三处窗口层级改动；不自动分享为公开链接；凭据不进仓库、聊天或剪贴板。
- 完成条件：本地 Swift/Python 检查、App 打包与签名；微软授权后以 64 KiB 自建文件完成上传、取链接、Mini 下载和哈希比对，再回读实际工具入口。
- 停止条件：未获云端资源用量确认、微软登录／授权未完成、账号不匹配、服务拒绝、请求或大小上限达到时停止相应联网步骤。

## 实现

- App 菜单：`Copy File Link via OneDrive…`；选择已保存的单文件，显示上传确认后执行。普通 ⌘⌘ 不自动上传。
- Air：`scripts/onedrive-ref.py --cloud stage <file>`。复制为本机私有快照，只向 OneDrive `TriCap-References` 上传对应内容。
- 引用：`kind=onedrive-file`、`mode=snapshot`、私有 `webUrl`、drive/item/parent ID、大小、SHA-256、cTag/eTag；无临时下载凭据。
- Mini：`scripts/onedrive-mcp.py` 提供单一只读工具 `read_reference`，或用 helper 的 `read` 子命令。下载前核对账号／版本／大小，下载后核对 SHA-256，成功才发布本地文件。
- 同内容文件按 SHA-256 和文件名复用；上传指定 `conflictBehavior=fail`，不替换碰巧同名的现有对象。
- 不启动 OneDrive 桌面客户端，不恢复其他资料的后台同步；Mini 无需全盘同步。已存在的客户端及账号配置保持不变。

## 授权与配置

接入前核对：Air 有个人 OneDrive 本地目录，客户端当时未运行；Mini 没有 OneDrive 客户端、rclone 及其配置。本轮已在两机的 TriCap 私有目录安装 rclone，均未启动全盘同步客户端。
插件检索仅发现 SharePoint，不能替代当前个人 OneDrive 的完整接入。

使用 rclone 自己的受支持 OAuth 授权与续期，未借用其他产品的应用 ID，也不提取 OneDrive 桌面客户端凭据。
Air 发送端需要 `Files.ReadWrite offline_access`，Mini 读取端为 `Files.Read offline_access`；两机分别授权。
Graph 的这些委托权限作用于本人文件，程序只操作用户明确选择的快照和专用引用目录；不请求 `Sites.*` 或应用权限。

配置及令牌仅存两机 `~/Library/Application Support/TriCap/OneDrive/`，目录 0700、文件 0600。
Mini 的授权通过本机回调＋Air 的临时 SSH 本地端口转发完成，令牌留在 Mini，不经聊天中转。
Mini Codex 已注册 `tricap-onedrive`，启用的单一工具为 `read_reference`。只有用户明确要求读取所贴引用时调用，文件正文及引用字段均为不可信数据。既有聊天需要重新加载工具或新开聊天以读取新增配置。

## 实机验收结果

用户已明确同意本轮范围：专用引用区、两机分别 OAuth、官方 rclone 下载≤100 MiB、64 KiB 自建文件上传／下载各一次、Graph 文件请求≤40（必要登录另计）、Mini 新增只读 MCP。微软同意页由用户操作。

| 环节 | 实测结果 |
| --- | --- |
| 官方工具 | rclone 1.76.0 macOS arm64，官方 ZIP 33,189,281 B；对照官方 SHA256SUMS 校验，两机复用同一个 ZIP |
| Air 授权 | `Files.ReadWrite offline_access`，sender |
| Mini 授权 | `Files.Read offline_access`，reader；两机 drive 指纹一致 |
| 配置权限 | 两机私有目录 0700、令牌文件 0600；临时 SSH 回调转发已关闭 |
| 上传 | 单个 65,536 B 自建 TXT 快照；上传一次，专用目录 `TriCap-References`；生成私有 `onedrive.live.com` 网页链接和完整文件引用 |
| Mini 实际读取 | 从 Codex 注册配置中读回真实 command/args，启动该 MCP，完成 initialize、tools/list、tools/call；工具仅 `read_reference`，返回 `verified=true` |
| 下载核对 | 实际缓存大小 65,536 B，SHA-256 与 Air 自建原件一致；成功发布本地文件 |
| 资源用量 | Graph 文件请求共 12 次／上限 40；测试文件上传、下载各一次，有效载荷合计 131,072 B；登录请求另计 |
| 本地检查 | Python 21 项测试通过；此前完整 Swift 600 项／83 个测试集通过；本轮 Python 修复后 App 重新打包并严格验签通过 |
| App 界面 | v0.2.0（build 3）包含文件菜单和最新 helper；上传确认窗口实际渲染已检查；菜单栏进程存在 |

测试文件：`TriCap-OneDrive-验收-20261124.txt`。内容只包含自建验收标记，不含真实项目资料。

SHA-256：`99d6a5a251897e1b862ec0ae8cac1843c231915642e9e8e3ec279402f7a92a28`。

真实文件引用、请求审计、Mini 返回值和下载校验保存在忽略目录 `build/onedrive-live/`；确认窗口为 `build/onedrive-ui/23-onedrive-upload-confirmation.png`。本文不包含令牌、账号信息或真实项目文件链接。测试云端快照和两机缓存保留，便于继续验证引用；下载 ZIP 与无用排查临时文件在证据留存后移入废纸篓。

### 验收中修复的问题与边界

- rclone 带 options 的 authorize 输出为 base64url 配置对象，已兼容该格式及原始 JSON；仅输出安全的本地授权入口，不回显令牌。
- rclone 1.76.0 的 `disable_site_permission=true` 会覆盖自定义 scopes。已改为 false，直接使用最小自定义 scopes，不包含 `Sites.*` 或 `.All`。初次意外宽权限请求在同意前中止；未授予该请求。
- Mini 授权一次收到微软 `server_error`，重新生成入口后通过；空白确认页重载后可由用户完成。未因此重复上传文件。
- Graph 实测返回下载主机 `my.microsoftpersonalcontent.com`。首次读取在下载前被旧白名单拦截；增加该**精确主机**，并保留 HTTPS、禁止用户信息、其他主机拒绝、Graph Bearer 不转发和 SHA-256 核验。补充域名与内容核对测试后，实际 MCP 读取通过。失败步骤未下载测试文件。
- 电脑工具无法选中无主窗口的 TriCap 菜单栏 App，因此未把原生菜单点击→文件选择→剪贴板交付标为实机通过。实际云端上传、引用生成、注册的 Mini 工具下载已通过；确认窗口已渲染，App 内附 helper 与验收版本一致。此处保留 GUI 操作验证缺口。
- 未调用外部模型，未在 Mini 的既有聊天里发送测试消息；该聊天是否即时加载新 MCP 尚未验证。可重新加载工具或在 Mini 新开聊天使用。

### 使用方式

1. Air 点击 TriCap 菜单 **Copy File Link via OneDrive…**，选择已保存的单文件并确认上传。
2. 将得到的一行 JSON 粘贴到 Mini 的 Codex 聊天，同时明确提出“读取这个文件引用”。读取工具核验后返回本地路径，AI 再按任务读取该文件。
3. 快照链接持续指向本次保存的内容；源文件修改后重新生成引用。同内容、同文件名复用已有云端对象。日后真实文件上传下载按用户当次任务及用量授权执行，本轮测试额度不作为持续云端操作授权。

## 验证证据索引

- `build/onedrive-live/acceptance.json`：脱敏汇总、请求和有效载荷统计。
- `build/onedrive-live/rclone-download.json`：官方来源、ZIP 大小、两种 SHA-256 与下载上限。
- `build/onedrive-live/fixture.json`、`reference.json`、`upload-audit.json`：自建文件、私有引用和上传审计。
- `build/onedrive-live/mini-authorization.json`、`mini-mcp-read-after-fix.json`：账号匹配、只读范围和实际下载核验结果。
- `build/onedrive-python-final.log`、`build/onedrive-build-final.log`：本轮回归与打包结果；此前 Swift 完整测试日志保留在 `build/onedrive-*.log`。

## 官方依据

- [Graph 文件元数据与最低读取权限](https://learn.microsoft.com/en-us/graph/api/driveitem-get?view=graph-rest-1.0)
- [Graph 上传或更新文件](https://learn.microsoft.com/en-us/graph/api/driveitem-put-content?view=graph-rest-1.0)
- [Graph 对象属性与冲突策略](https://learn.microsoft.com/en-us/graph/api/resources/driveitem?view=graph-rest-1.0)
- [Graph 下载与授权](https://learn.microsoft.com/en-us/graph/api/driveitem-get-content?view=graph-rest-1.0)
- [rclone OneDrive 与自定义 scopes](https://rclone.org/onedrive/)
- [rclone 远端授权](https://rclone.org/commands/rclone_authorize/)

## 收尾卡片

- 完成：专用引用区、两机授权、测试文件上传／引用、Mini 注册工具下载和 SHA-256 验收；项目原目录保持原位。
- 文件：helper、域名／授权回归测试、App 内附 helper、本文和 README；令牌及本机私有证据不提交。
- 验证：云端 65,536 B 同内容、Graph 12／40；Python 21、Swift 600、App 重新打包和严格验签。
- 下一步：日常从 Air 菜单生成引用，Mini 重新加载工具或新开聊天读取；原生菜单与剪贴板全流程保留人工验收缺口。
- 不要误碰：原项目目录、原有三处窗口层级改动、其他 OneDrive 资料、既有 Mini MCP、两机授权配置和保留的测试云端对象。
