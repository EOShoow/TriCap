# TriCap v0.3.6 源码预发布

本版本将双击 `⌘` 窗口引用重构为**浮窗圆点暂存条**，并新增**飞书内嵌子页与附件穿透**及**单行紧凑引用格式**：

- **浮窗圆点暂存条（Reference Dot Shelf）**：双击 `⌘` 每采集 1 条引用增加 1 个圆点（不抢源窗口焦点），**不拖拽直接 `⌘V` 即可粘贴全部引用**；悬停圆点查看标题与摘要；拖单点投放单条、单击多选圆点后拖任一选中点投放所选子集、左侧手柄随选区切换「全部 N / 已选 M」（支持拖出或单击复制并自动交回焦点）；成功拖入外部目标后自动移出圆点，按住 `⌥` 拖出或取消均保留；双击圆点或点编辑图标可打开 `Reference Clipboard` 精细改字。
- **拖拽兼容与自定义停靠**：拖拽源写入 `public.utf8-plain-text` 与 `public.plain-text` 并声明 `.copy` / `.generic` / `.move` 操作掩码，兼容更多 Electron / WebView 编辑器；浮窗左侧配备 6 点拖移握把，支持任意拖动并按屏幕持久化，也可在右键菜单或 **Settings → General** 中切换四角停靠与重置位置。
- **飞书双层穿透与邮箱区分**：双击 `⌘` 按鼠标所在位置穿透飞书主窗口内的侧边抽屉与子页面——飞书邮箱按封独立保留主题/发件人/时间，飞书审批抽屉可提取审批链接、标题、编号及鼠标指向的完整附件文件名，飞书内嵌云文档/知识库/多维表格可直接提取子页链接与标题；同窗不同附件各自独立成点。
- **单行紧凑引用排版**：普通引用合并为一行 `{...}`，保留网页链接、窗口 ID、PID、App 标识、来源主机及对象字段；所选原文与多文件清单保留各自换行。

```text
{[飞书审批 · 示例合同审批](https://approval.feishu.cn/desktop/web/sidebar/detail#/task-detail/demo) · 编号 `DEMO-01` · 附件 `SampleContract.pdf` · 窗口 `31752` · PID `32143` · App `com.electron.lark` · 来源 `Mac-mini.local`}
帮我核对这份合同条款。
```

源码对应 0.3.6（build 12），配置的最低系统版本为 macOS 14.0。从源码构建使用 `./scripts/build-app.sh release`。本次验证为 Apple Silicon 构建（650 项 Swift 测试通过），公证安装包待完成 Developer ID 签名与 Apple 公证后发布。

[窗口引用使用说明](https://github.com/EOShoow/TriCap/blob/v0.3.6/docs/window-object-references-2026-12-03.md)
