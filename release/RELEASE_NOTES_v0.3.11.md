# TriCap v0.3.11（build 18）

## 更新内容

1. **Antigravity 多 pin 标签页 / 多 `AXWebArea` 会话 ID 精准提取**
   - 单遍全量扫描窗口内 `AXWebArea`（单父节点上限 64，显式区分 AX IPC 通信失败与空叶节点，输出扫描完整性标记），取代只取 DOM 第一个旧页的做法。
   - 三档唯一 ID 选型（完整精确 → 单侧去工作区后缀精确 → 截断前缀），任一档多 ID 歧义或标题冲突立即拒绝旧页并回退至 `~/.gemini/antigravity/conversation_summaries.db` 按窗口会话标题解析；空标题/通用标题下先检查全部优先链冲突（含零尺寸候选），不盲猜缓存旧页。
   - 对 Antigravity / Codex 优先使用实时 `ax?.title`，并在快照中独立保留 `sessionTitle`，避免编辑器扩展文件名覆盖导致查库与去重失效。
2. **Chrome / 浏览器多 pin 标签页与本机/局域网 AGY URL 支持**
   - 解耦浏览器活动标签校验与跨机 URL 过滤，本机回环（`127.0.0.1`、`localhost`、`[::1]`）及私网/Tailscale IPv4/IPv6（带 `?project=<uuid>`）的 AGY 标签页均可提取 `conversationId` 且不泄露回环外链；严格使用 `inet_pton` 校验私网 IP，杜绝公网地址误匹配。
   - 同窗不同浏览器标签页（`pageURL`）与未解析会话标题（`sessionTitle`）分别保留独立圆点，不再互相覆盖；同一会话从无 ID 补齐为已解析 ID 时原地升级，不产生重复圆点。
3. **Codex `state_5.sqlite` 显示名查库修复**
   - 优先查询权威 `state_5.sqlite`（先查 `threads.name` 再查 `threads.title`，支持 `cwd` 限定与 `unicodeScalars` 前缀长度对齐），歧义时立即停止降级，仅无命中或读取失败时回退 `session_index.jsonl`。
4. **完整包含 v0.3.10 看板捕获动效与 v0.3.9 30 秒断批/自动隐藏**。

## 验证

- `./scripts/test.sh`：675 项 Swift 测试（89 suites）全部通过。
- 本机 Codex（`--role verifier`）多轮独立只读复验 `PASS`。
- `./scripts/build-app.sh release` 与 `codesign --verify --deep --strict` 校验通过。
