# TriCap

A native macOS menu-bar tool for region screenshots and short animated-WebP clips. Everything
happens on your Mac by default. Optional OneDrive file references upload only a file you explicitly
select and confirm; they require your Microsoft authorization. No telemetry or capture cloud sync.

---

## What it does

- **First launch** shows a short Getting Started window: where the menu-bar icon is, how to grant
  Screen Recording, and what the shortcut is. Reopen it any time from the menu or Settings → About.
- **Screenshot shortcut** (default `⌥⇧5`) opens a full-screen region picker across every display.
- In the picker: **hover a window** to highlight it and **click** to capture just that window, or
  **drag** for a free region. Edges snap to nearby windows and screen borders; hold **Option**
  while dragging to turn snapping off. Press **R** to switch to **recording** mode (**S** switches
  back), **Esc** cancels.
- **A screenshot goes straight to the clipboard** by default — no editor window, no file written.
  Paste it wherever you were already working. Settings can switch this to "open the editor", and
  the menu keeps a separate **Screenshot and Edit…** entry either way.
- **Pin shortcut** (default `F3`) pins whatever image is on the clipboard as a borderless floating
  window that stays above ordinary windows, follows you across Spaces and full-screen apps, and
  never steals keyboard focus. Drag to move, scroll or pinch to zoom, right-click for original
  size / fit to screen / opacity / copy / save / close. **Esc** closes the frontmost pin, and the
  menu can close them all. With no image on the clipboard nothing is created — just a short notice.
- **Esc** cancels from anywhere, throughout the countdown *and* the recording — TriCap claims a
  system-wide Escape for that span only and releases it the moment the recording ends. The HUD's
  **Stop** button is a click; there is no global stop key.
- Recording gets an optional **countdown**, a floating **stop** control with live elapsed time and
  frame count, and **head/tail trimming** in the editor.
- **Annotate** with arrow, rectangle, text, freehand pen and mosaic — with undo/redo. For a clip
  the annotations become a **fixed overlay composited onto every frame**.
- **Export** PNG, JPEG, static WebP, or Animated WebP.
- **Copy a reference** to the clipboard: a *relative* Markdown/Obsidian image reference when the
  file lands inside your configured vault root, otherwise the absolute file path.
- **Press ⌘ twice** (or **Copy Front Window for Claude**) to copy the front window's app, title and
  window ID for Claude. Paste it into your conversation and add your request.
- **After saving**, a confirmation tells you the file name, the folder, the size, and exactly what
  went on the clipboard — with a **Show in Finder** button.

Animated-WebP defaults: **12 fps, ≤ 15 s, long edge ≤ 1440 px, quality 80, loops forever, no audio.**

### 动图直接粘贴

录制完成后自动复制完整动图，编辑器默认按钮和 Return 操作为 **Copy**。
裁剪、截短或标注后，按 **Copy** 复制当前版本；只有主动点 **Save** 或按 `⌘S` 才保存 WebP 到设置的目录。

剪贴板同时提供 Animated WebP、GIF 和临时 GIF 文件表示，兼容读取图片数据或文件的应用。
临时文件位于系统临时目录，剪贴板被替换后保留 5 分钟供接收应用完成导入，再自动清理；它不出现在保存目录。
GIF 使用 256 色及 10 ms 时长精度；保存的 WebP 保留原有编码设置。接收应用仍可按自身规则压缩或转换附件。

无需录屏权限的流程验收：`TriCap --selftest-animation-clipboard <测试输出目录>`。
它使用独立剪贴板，检查自动复制、编辑后复制、只有主动保存才落盘、关闭取消及较新剪贴板内容保护。

---

## Requirements

| | |
|---|---|
| macOS | 14.0 or later (developed and verified on macOS 26.5.2, Apple silicon) |
| Toolchain | Swift 6.0+ — **Xcode is not required**, Command Line Tools are enough |
| Dependencies | none at runtime; libwebp is compiled into the binary |

**Building on older SDKs.** The source deliberately avoids relying on `Sendable` annotations that
only the newest SDKs carry (`CIContext`, `CGColorSpace` and friends gained them recently), so a
macOS 15-era Command Line Tools install should compile it too. If your default CLT reports an
SDK/compiler mismatch, `sudo xcode-select -s` to a matching CLT first. That said: **building from
source is the contributor path, not the install path** — a notarized DMG is the plan for trying
TriCap out, and until it exists the honest answer to "how do I install this" is "you don't, yet".

TriCap uses only public Apple APIs: ScreenCaptureKit, AppKit/SwiftUI, Core Graphics, Core Text,
ImageIO, and Carbon's `RegisterEventHotKey`. It does not touch the system screenshot app or any
private interface.

---

## Build and run

```bash
./scripts/build-app.sh debug
```

That produces `build/debug/TriCap.app`. For an optimised build:

```bash
./scripts/build-app.sh release
```

`build-app.sh debug` keeps the Debug configuration and diagnostics, while compiling the executable
with Swift optimisation. This matters for the pixel-based content picker: an unoptimised Swift
build makes its full-screen scan visibly slow. Use plain `swift build -c debug` when stepping
through the code in a debugger; use the script when testing the app's interaction speed.

Then launch it:

```bash
open build/release/TriCap.app
```

TriCap has no Dock icon — look for the viewfinder icon in the menu bar.

> **Why a script instead of `xcodebuild`?** This project is a SwiftPM package, because the machine
> it was written on has Command Line Tools but no `Xcode.app` (so `xcodebuild` is unavailable).
> SwiftPM emits a bare executable; a menu-bar app needs a bundle with an `Info.plist` for
> `LSUIElement` and for the bundle identifier that TCC keys screen-recording permission on.
> `scripts/build-app.sh` does exactly that packaging step and nothing else.

### Tests

```bash
./scripts/test.sh
```

579 test cases. The wrapper exists because SwiftPM does not put the Command Line Tools copy of
`Testing.framework` on the search path unless Xcode is the active developer directory; the script
adds the `-F` and `-rpath` flags that make `swift test` work with CLT only. With Xcode installed,
plain `swift test` also works.

### End-to-end self-test

```bash
./scripts/build-app.sh debug
caffeinate -dimsu .build/debug/TriCap --selftest ./build/selftest
```

`caffeinate -dimsu` keeps the display awake: if the screen sleeps mid-run, ScreenCaptureKit serves
a frozen composite and every recording collapses to one frame. The self-test detects that state
and reports the affected expectations as **SKIP** rather than PASS or FAIL.

Drives the real pipeline — permission, ScreenCaptureKit still capture, annotation compositing,
PNG/JPEG/WebP encoding, a 5-second recording, trimming, animated-WebP encoding — and re-reads
every file it writes. Prints `ALL CHECKS PASSED` or names the failing check. **It captures a real
region of your screen** into `build/selftest/`, which is git-ignored.

### UI snapshots

```bash
.build/debug/TriCap --render-ui-snapshots ./build/ui-snapshots
```

Renders the real settings tabs, the Getting Started window, the editor (still, clip and
single-frame clip), both selection-overlay modes, the recording HUD and countdown, the post-export
confirmation, and the status-item icon offscreen to PNG. Useful for eyeballing the interface
without a screen-recording tool.

Two of them double as a regression check on visual-region detection:
`20-selection-visual-region.png` puts the real overlay over a synthetic desktop and highlights
whatever the detector actually found in it, and `21-visual-region-detection.png` draws every
candidate over four fixtures with its confidence. Neither rectangle is a number typed into the
renderer, so if detection regresses the images change — or the render fails outright, because
finding nothing is an error there.

---

## Permission

TriCap needs **Screen & System Audio Recording**. macOS asks once, the first time you capture.

- If you decline, macOS will **not ask again** — you have to enable TriCap under
  *System Settings → Privacy & Security → Screen & System Audio Recording* and relaunch it.
  TriCap detects this state and offers a button that opens the pane directly.
- Newly granted permission does not always apply to an already-running process, so TriCap tells
  you to relaunch when the switch is on but capture still fails.
- **Input Monitoring** is optional and only for the ⌘⌘ window reference: a bare modifier cannot be
  a Carbon hot key. TriCap asks only when you click **Turn On ⌘⌘ Shortcut…**; the listen-only tap
  sees that ⌘ was pressed twice, never which keys you type. Without it the menu command still works.
- **Automation** is optional for including a browser page URL in a window reference. macOS asks
  when you first reference a supported browser. Declining keeps the window-reference feature
  working, with no URL; allow TriCap under *Privacy & Security → Automation* to add URLs later.
- TriCap never records audio and has no microphone, camera, location or network entitlement.

**Ad-hoc signing caveat.** `build-app.sh` signs the bundle ad-hoc by default, so its TCC identity
is the code-directory hash, which changes on every rebuild — macOS then treats each build as a
different app and asks for permission again. Set `CODESIGN_IDENTITY` to a stable Developer ID
identity to avoid that. The distributable DMG workflow is documented in the [release plan](release/RELEASE_PLAN.md).

---

## Using it

1. Press `⌥⇧5` (or pick **Capture Region…** / **Record Region…** from the menu).
2. Click a highlighted window or content rectangle, or drag out a region. The readout shows the exact pixel size.
   Hold `Option` while dragging to ignore snapping. `R`/`S` toggle screenshot vs recording;
   `Esc` cancels.

   TriCap also highlights rectangles the window list cannot name — the image canvas inside a
   viewer, a document page, a panel — by reading the edges out of the screen content. The badge
   says **click to capture content** when that is what is on offer, and those edges join the ones
   a drag snaps to. Visual content rectangles keep a 3-source-pixel inward guard so an
   anti-aliased, dark or coloured rim stays outside the capture. When nothing is confident enough,
   you get the window, exactly as before.
3. A screenshot is **on your clipboard** — paste it. To annotate instead, use **Screenshot and
   Edit…** from the menu, or switch the default in Settings → General.
4. For a recording: the countdown runs, then record. Click **Stop** to finish, or press `Esc` —
   from any app — to abandon it, during the countdown or during the recording.
5. Annotate. `⌘Z` / `⇧⌘Z` undo and redo. For a clip, drag the **Start**/**End** handles to trim
   and the **Frame** handle to scrub.
6. **Save**. The file lands in your save folder and the reference goes to the clipboard.

### 引用窗口给 Claude / Cowork / Codex

在目标窗口里**连按两下 `⌘`**（或同时按住左右两个 `⌘`），TriCap 复制简洁的 Markdown 引用。
普通引用把标题、来源 Mac、App 标识、窗口 ID 和 PID 放在同一行。支持的浏览器标题也可点击跳转到当前网页。
支持的 App 还可带上所选文件路径、飞书群 ID、选区或 Monitor VNC 的远端窗口。
飞书邮箱中打开一封邮件后双击 `⌘`，引用会带邮件主题。辅助功能公开发件人和时间时也会附上。
飞书主窗口中，将鼠标移到审批抽屉、内嵌文档或附件，再双击 `⌘`，可引用对应子页。审批链接会附上可读的标题与编号，命中文件时再附上文件名。光标在聊天区时采集聊天上下文。
窗口引用全程使用元数据。微信可引用窗口和系统公开的标题。具体字段和权限见[应用对象引用](docs/window-object-references-2026-12-03.md)。
粘贴到 Claude 或 Codex 后，在右花括号后的新行写提示词。

```text
{[飞书审批 · 示例合同审批](https://approval.feishu.cn/desktop/sidebar#/task-detail/fixture-1) · 编号 `FIX-01` · 附件 `Fixture Contract A.pdf` · 窗口 `17` · PID `42` · App `com.electron.lark` · 来源 `FixtureMac.local`}
```

多条普通引用每条占一行。所选文字和多个文件的清单保留各自的换行。

双击 `⌘` 后，浮窗每条引用显示一个圆点，直接 `⌘V` 粘贴全部。普通窗口和同一个飞书附件重复采集时原位刷新。同一窗口中的不同审批单、附件和聊天可各占一个圆点，飞书邮件每次独立保留。引用可跨时间累积，清空时浮窗收起。

悬停可看标题和定位摘要。直接拖圆点投放单条，单击多个圆点可多选。左侧「全部 N」或「已选 M」手柄支持拖出对应引用，也可单击复制后 `⌘V`。目标接收后移出对应圆点，按住 `⌥` 时保留。双击圆点或点编辑图标可修改文字，菜单 **Reference Clipboard…** 也能打开编辑器。系统剪贴板被其他 App 改写后，移除圆点会保留那次复制的内容。

用最左侧六点握把拖移浮窗，松手后自动记住位置。握把右键菜单和 **Settings → General → Reference shelf position** 都可切换四角停靠，**Reset Position** 恢复默认右上角。

双击 `⌘` 需要一次性授权「输入监控」：菜单 **Turn On ⌘⌘ Shortcut…** 或
Settings → General → Window reference for Claude → **Turn On…**。
未授权时，菜单 **Copy Front Window for Claude** 做同样的事。
需要原始字段时，用 **Copy Front Window as JSON** 复制当前窗口的完整数据。

浏览器网址需要一次性允许 TriCap 的「自动化」访问；拒绝授权、读取超时、窗口标题或位置不匹配时，
仍复制窗口信息，只省略 `url`。仅附加 HTTP/HTTPS 网页地址，不附加浏览器内部页面、本地文件、
loopback 地址或带账号密码的 URL；保留文档参数和定位锚点。

`pid`、`windowId` 只适用于 `sourceHost` 对应的电脑。Mini 上的 AI 可根据 `url` 打开同一页面，
仍需 Mini 自己的网络连接、登录状态和文档权限；不会继承 Air 的浏览器会话或未保存界面状态。
窗口引用不会自动发送消息、保存截图或调用外部模型；网页引用不验证网络可达性。

### OneDrive 文件链接（可选）

菜单 **Copy File Link via OneDrive…** 选择一个已保存的文件，确认后仅上传该文件的快照至
OneDrive 的 `TriCap-References` 目录，复制一行包含私有网页链接、对象 ID、版本和 SHA-256 的 JSON。
原文件及项目目录保持原位。单文件上限 50 MiB；同内容、同文件名复用已有对象，已有对象冲突时保留云端对象。

Air 发送端需要微软 `Files.ReadWrite` 委托授权；Mini 读取端只需 `Files.Read`。凭据保存在各机
`~/Library/Application Support/TriCap/OneDrive/` 私有目录，不进入剪贴板或仓库。
Mini 的只读 MCP 工具 `read_reference` 下载当前明确引用的文件，核对版本、大小及 SHA-256 后返回本地路径。
两机都无需把整个项目搬入云盘；Mini 无需安装 OneDrive 同步客户端。

这是显式选择、确认后联网的独立入口；普通 ⌘⌘ 的行为沿用窗口／网页引用。
2026-11-24 已用 64 KiB 自建文件完成 Air 上传、私有链接生成和 Mini 注册工具读取，SHA-256 一致。
在 Mini 重新加载工具或新开 Codex 聊天，将引用 JSON 粘贴并明确要求读取即可。
接入与验收状态见 [OneDrive 文件引用记录](docs/onedrive-file-reference-2026-11-24.md)。

### Pinning

Press `F3` (or **Pin from Clipboard**) to float the clipboard image over everything else — handy
for keeping a reference visible while you work in another app.

| | |
|---|---|
| Move | drag anywhere on the image |
| Zoom | scroll, or pinch on a trackpad — anchored under the pointer, 10 %–800 % |
| Opacity | right-click → **Opacity** |
| Right-click | Original Size, Fit to Screen, Opacity, Copy, Save…, Close, Close All |
| Close | `Esc` closes the frontmost pin; the menu closes them all |

Up to 12 pins at once, with a combined ceiling of ~120 megapixels; beyond that TriCap says so
instead of quietly exhausting memory. A pin never becomes the key window, so your typing keeps
going to whatever app you were in, and it floats at the ordinary floating-window level — never
high enough to sit over a system password prompt.

### Settings

- **General** — screenshot shortcut and pin shortcut (click and press keys), what a screenshot does
  afterwards, recording countdown, permission status.
- **Quality** — a named quality preset, the screenshot format, and an *Advanced* section with the
  real encoder parameters. See [Quality](#quality) below.
- **Output** — save folder, Markdown/Obsidian vault root, reference style (`![](path)` or
  `![[path]]`), filename prefix, clipboard behaviour.
- **About** — what TriCap is, and a way back to Getting Started.

---

## Quality

Most people should pick a preset and never look further:

| Preset | Screenshot quality | Recording longest edge | Recording frame rate | Animation quality |
|---|---|---|---|---|
| Smaller file | 65 | 960 px | 10 fps | 60 |
| **Balanced** (default) | 85 | 1440 px | 12 fps | 80 |
| Sharper | 95 | 1920 px | 15 fps | 90 |
| Up to 4K | 100 | 3840 px | 20 fps | 95 |

Every number is a real encoder argument, not a label — `QualityPresetTests` asserts the mapping.

*Up to 4K* is a ceiling, not "original size": it caps the long edge at 3840 px, which is still a
downscale on a larger display, and it deliberately stops short of the 30 fps and quality-100
ceilings — those multiply what a recording holds in memory for a difference few people would see.

**What drives file size.** For a recording, resolution and frame rate usually matter more than the
quality factor: fewer pixels and fewer frames means less to encode at all, while the quality factor
only changes how hard each frame is squeezed. How much more depends entirely on what is on screen
— a mostly-still window behaves very differently from playing video — so TriCap does not quote a
ratio it has not measured.

**PNG has no quality setting** and TriCap does not pretend otherwise. PNG is lossless: the encoder
takes no quality argument, so the Advanced section shows *Lossless — no setting* for PNG and a
stepper for JPEG, WebP and Animated WebP. (`QualityParameterRealityTests` encodes the same image
at quality 1 and 100 and asserts PNG's bytes are identical while the lossy formats' are not.)

**Your own values are never overwritten.** Editing anything in Advanced switches the preset to
**Custom** and keeps your numbers. Settings written by a build that had no presets load as Custom
with every value preserved — TriCap will not silently change the quality you were already getting.
Picking a preset is the only thing that writes those values.

### The clipboard reference

If the exported file is inside the configured vault root you get a relative reference:

```markdown
![clip](assets/clip.webp)
```

If it is anywhere else you get the plain absolute path, because a relative link would be a lie.
Containment is checked component-wise on symlink-resolved paths — so `/tmp` and `/private/tmp`
agree and `/Vault` does not swallow `/VaultBackup` — and names are compared using the *volume's own*
case rule, because on a case-sensitive volume `Vault/` and `vault/` really are different folders.
If a network volume cannot report that rule, TriCap conservatively uses an absolute path rather
than risk copying a relative reference that will not resolve.

---

## Design notes worth knowing

**Coordinate spaces.** Four of them, converted in exactly one file
([Coordinates.swift](Sources/TriCapKit/Coordinates.swift)): AppKit global points (bottom-left
origin, +y up), Quartz global points (top-left, +y down), display-local points, and display
pixels. A fifth — capture pixels — differs from display pixels only when the long-edge cap
downscales a recording; `CaptureRegion` carries both so they cannot be confused. Selections snap
*outward* to whole pixels and are clamped to the display.

**Colour.** Everything renders and exports as 8-bit **sRGB**, opaque, `R G B X`. Capture first
uses the source display's public colour profile and records whether the screen is wide-gamut or
extended-range; only then does TriCap convert to sRGB. P3/HDR downscaling preserves that provenance,
and the editor surfaces the conversion instead of silently discarding it.

**Memory.** A recording is bounded three ways: frame count (`fps × duration + 1`), a byte ceiling
on the retained frame buffer (512 MB by default), and the long-edge cap on each frame. Frames are
held PNG-compressed, and the animated encoder pulls them back one at a time, so peak usage is one
decoded frame rather than the whole clip.

**Static screens.** ScreenCaptureKit only sends a frame when the picture changed, so TriCap
measures a recording's length with a monotonic clock rather than from frame timestamps. A
recording of one second of motion followed by fourteen static seconds is a fifteen-second
animation whose last frame holds for fourteen seconds — and the duration limit still stops it on
time even if nothing ever moves.

**Animated-WebP frame coalescing.** libwebp merges a frame identical to its predecessor into that
frame's duration. The stored frame count is therefore often *lower* than the number submitted —
this is correct and shrinks the file without changing playback. If *nothing* moved for the whole
recording, libwebp drops the animation chunk entirely and writes a single-frame still WebP;
TriCap keeps that file and tells you nothing moved.

**Modifier-less shortcuts.** A hot key with no modifier is swallowed system-wide, so binding one
to a letter would make that letter untypeable everywhere. The allow list is therefore *exactly*
the function row (F1–F20) — see `HotKeyCombo.bareKeyAllowList`. `F3` is also Mission Control's
factory binding: if the registration fails TriCap says so and asks for a different key rather than
silently substituting one. The screenshot and pin shortcuts register, migrate and roll back
independently, so a failure on one never disturbs the other.

**One Escape, several claimants.** Carbon registers a given combination once, so a recording that
wants Escape and an open pin that also wants it cannot both call `RegisterEventHotKey`.
`PriorityHotKeyClaim` keeps a single registration and a stack of handlers: the most recent claimant
receives the key, and popping it hands the key back to the one underneath.

**App icon.** [scripts/generate-icon.swift](scripts/generate-icon.swift) *is* the icon source —
Core Graphics paths, no binary design file and no third-party art. It emits the 1024 px master,
the full `.iconset`, and light/dark contact sheets; `iconutil` turns the iconset into
`Resources/AppIcon/TriCap.icns`, which `build-app.sh` copies into the bundle before signing. The
menu-bar item is unrelated: it stays a monochrome SF Symbol template so it tints correctly.

---

## What TriCap is — and is not

TriCap is a **notes-first capture tool**: select a region, record a few seconds, get an animated
WebP and a Markdown/Obsidian reference on the clipboard, pin an image above your work.
These capture features work locally. Optional OneDrive file references use a separate, explicitly
confirmed upload action and separately authorized Mini reader.

It is **not** a general-purpose screenshot suite and does not compete with one. Snipaste, CleanShot
and friends have spent a decade on element detection, pixel nudging, capture history, colour
pickers, HTML pins and twelve annotation tools — if you need those, use them (they're good; run
both). Chasing that feature set would produce a worse copy of someone else's product and dilute
the one promise the incumbents structurally can't match: **nothing in this codebase talks to the
network for capture — no update checks, no telemetry, no activation.** The only optional cloud
path is the OneDrive file-reference helper; its upload scope, credential handling and read-only
receiver are reviewed separately.

## Not implemented (deliberately)

OCR, scrolling capture, automatic sensitive-information detection, audio, cloud sync, GIF / APNG /
WebM, a full capture history library, App Store distribution — and the general-purpose screenshot
feature set described above.

---

## Licensing

TriCap bundles [libwebp](https://chromium.googlesource.com/webm/libwebp) 1.6.0 (BSD-3-Clause) —
see [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) and [docs/LIBWEBP.md](docs/LIBWEBP.md).

## Further reading

- [ARCHITECTURE.md](ARCHITECTURE.md) — module layout and the decisions behind it
- [REQUIREMENTS.md](REQUIREMENTS.md) — what was specified and where it is implemented
- [REVIEW_HANDOFF.md](REVIEW_HANDOFF.md) — verification commands, results, and what is *not* verified
