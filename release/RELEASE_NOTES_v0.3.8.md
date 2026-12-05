# TriCap v0.3.8（build 15）

## 更新内容

1. **Antigravity 会话 ID 自动提取（`conversationId`）**
   - 双击 `⌘` 采集 Antigravity 窗口时，优先直接从 `AXWebArea` 本地会话 URL（`https://127.0.0.1:<port>/c/<uuid>`）精确提取 `conversationId` 及完整标题；AX 未暴露时兜底只读查询 `~/.gemini/antigravity/conversation_summaries.db`（精确匹配 + 截断前缀唯一匹配，冲突不猜）。
   - 单行引用附带 `会话 \`<uuid>\``，JSON 同步输出 `conversationId`。
2. **Codex 会话 ID 自动提取（`threadId`）**
   - 保留 AX `codex://threads/<uuid>` 链接解析，新增从聊天工具栏取标题并只读反查 `~/.codex/session_index.jsonl`（最新重命名优先）及 `~/.codex/state_5.sqlite`（支持同 `cwd` 消歧）补齐 `threadId`。
   - 单行引用附带 `聊天 \`<uuid>\``。
3. **飞书会话 ID 与同窗口多会话独立保留**
   - 提升飞书会话列表 AX 扫描上限至 250，继续支持 AX `oc_` 提取与 `lark-cli` 精确群名反查。
   - 圆点暂存条将 `sessionID`（`conversationId` / `threadId` / `chatId`）纳入去重键：同一窗口切换不同会话分别双击 `⌘`，暂存条各自保留独立圆点，不再互相覆盖；同一会话重复采集仍原位更新。
4. **圆点右键「复制会话 ID」**
   - 当圆点条目带有会话 ID 时，右键菜单新增 **「复制会话 ID」**，一键复制纯 UUID 或 `oc_...`。

## 验证

- `./scripts/test.sh`：656 项 Swift 测试（89 suites）全部通过。
- `codesign --verify --deep --strict` 校验通过。
