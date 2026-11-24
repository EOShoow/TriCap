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

Air 有个人 OneDrive 本地目录，但本轮只读核对时客户端未运行。Mini 无 OneDrive 客户端，也无 rclone 及其配置。
插件检索仅发现 SharePoint，不能替代当前个人 OneDrive 的完整接入。

使用 rclone 自己的受支持 OAuth 授权与续期，未借用其他产品的应用 ID，也不提取 OneDrive 桌面客户端凭据。
Air 发送端需要 `Files.ReadWrite offline_access`，Mini 读取端为 `Files.Read offline_access`；两机分别授权。
Graph 的这些委托权限作用于本人文件，程序只操作用户明确选择的快照和专用引用目录；不请求 `Sites.*` 或应用权限。

配置及令牌仅存两机 `~/Library/Application Support/TriCap/OneDrive/`，目录 0700、文件 0600。
Mini 的授权通过本机回调＋Air 的临时 SSH 本地端口转发完成，令牌留在 Mini，不经聊天中转。
MCP 计划注册名为 `tricap-onedrive`；只有用户明确要求读取所贴引用时调用，文件正文及引用字段均为不可信数据。

## 验证与当前状态

- 离线 helper 测试已覆盖快照不移动原件、并发变更、去重、冲突保留、未上传、版本变化、错误账号、下载篡改、超长下载、符号链接、只读角色拒绝上传和私有配置权限。
- MCP 的 initialize／tools-list 离线握手通过，未访问 OneDrive。
- Python helper 共 18 项离线测试通过；Mini 已部署脚本并实际回读 initialize、tools-list、无效引用拦截，均未请求 OneDrive。两机已创建私有配置，Air 为 sender、Mini 为 reader，均尚无令牌。
- Swift 定向测试已通过（32 项、5 个测试集）；完整测试为 600 项、83 个测试集通过，v0.2.0（build 3）已打包，尚未替换当前运行进程。
- `codesign --verify --deep --strict` 通过；实际上传确认窗口已渲染并检查，图片为 `build/onedrive-ui/23-onedrive-upload-confirmation.png`。
- 云端请求、测试文件上传下载、Mini MCP 注册目前均未执行。
- 曾提出两机只读授权方案；因 OneDrive 客户端未运行，方案调整为 Air 直接上传、Mini 只读。实际联网前需按更新后的读写范围确认，不能把旧的只读确认用于上传授权。
- 更新后的确认范围：官方 rclone 下载不超过 100 MiB，两机复用；只上传、Mini 下载一个 64 KiB 自建测试文件各一次，有效载荷 128 KiB；Graph 文件请求不超过 40 次，必要登录请求另计；Mini Codex 新增一个只读 `tricap-onedrive` MCP。当前仍待用户确认，未将等候时间当作授权。

日志位于忽略的 `build/onedrive-*.log`。本记录不包含账号凭据或真实项目文件链接。

## 官方依据

- [Graph 文件元数据与最低读取权限](https://learn.microsoft.com/en-us/graph/api/driveitem-get?view=graph-rest-1.0)
- [Graph 上传或更新文件](https://learn.microsoft.com/en-us/graph/api/driveitem-put-content?view=graph-rest-1.0)
- [Graph 对象属性与冲突策略](https://learn.microsoft.com/en-us/graph/api/resources/driveitem?view=graph-rest-1.0)
- [Graph 下载与授权](https://learn.microsoft.com/en-us/graph/api/driveitem-get-content?view=graph-rest-1.0)
- [rclone OneDrive 与自定义 scopes](https://rclone.org/onedrive/)
- [rclone 远端授权](https://rclone.org/commands/rclone_authorize/)

## 收尾卡片

- 完成：文件引用、独立上传入口和只读 Mini MCP 的本地实现；未宣称云端链路通过。
- 文件：以上源码、测试与本文；配置和令牌位于应用支持目录，不能提交。
- 验证：见当前状态与构建日志，联网验收另行追加真实结果。
- 下一步：确认更新后的资源与授权范围，分别登录，测试一个自建文件，再验证 Mini 实际读取入口。
- 不要误碰：原项目目录、原有窗口层级改动、其他 OneDrive 资料、既有 Mini MCP、其他并行任务配置。
