# TriCap v0.3.1 源码预发布

双击 `⌘` 复制的窗口引用改为简洁的 Markdown。网页地址只出现一次，窗口 ID、PID、App 标识与来源 Mac 放在同一行。飞书群 ID、文件路径、选区及远端会话随实际引用附上。

每条引用用 `{}` 围住。剪贴板在最后一个 `}` 后留一个换行，便于直接接写提示词。需要完整原始字段时，可从菜单选择 **Copy Front Window as JSON**。

```text
{
[参考文档](https://example.com/guide)
窗口 `31752` · PID `32143` · App `com.google.Chrome` · 来源 `Mac-mini.local`
}
帮我总结这份文档。
```

源码对应 0.3.1（build 6），配置的最低系统版本为 macOS 14.0。从源码构建使用 `./scripts/build-app.sh release`。本次验证为 Apple Silicon 构建，公证安装包待完成 Developer ID 签名与 Apple 公证后发布。

[窗口引用使用说明](https://github.com/EOShoow/TriCap/blob/v0.3.1/docs/window-object-references-2026-12-03.md)
