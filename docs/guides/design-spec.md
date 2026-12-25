# Type4Me 设计规范（Apple SwiftUI · 玻璃材质）

> 文档类型：设计规范
> 文档状态：当前有效
> 首次发布：2026-12-25
> 适用范围：`Sources/Type4Me/UI/` 全部 SwiftUI 界面（设置窗口、悬浮条、面板、弹层）

本规范以 Apple Human Interface Guidelines 为依据，代码里所有视觉数值都收敛到
`Sources/Type4Me/UI/DesignSystem.swift` 的 `TF` token。新增界面只能引用 token，
不允许再写裸数字（`cornerRadius: 8`、`padding(.horizontal, 12)` 之类）。

引用约定：`page.md › Heading` 指 Apple HIG 对应页面，数值来源见
`references/tokens.md`（apple-design skill）。

---

## 1. 两条分层

Apple 的界面只有两层（`materials.md › Liquid Glass`）：

- **内容层**：文字、列表、卡片、设置分组、表单。用不透明底色或标准材质，**不使用玻璃**。
- **功能层**：悬浮在内容之上的控制与导航（录制悬浮条、气泡、菜单栏面板、弹层）。**只有这一层能用玻璃**。

判断方法：这个元素会挡住下面正在滚动/变化的宿主内容吗？会 → 功能层；不会 → 内容层。

## 2. 颜色

语义化命名，禁止在视图里写死色值。所有颜色走 `TF.*`，且必须同时定义 light / dark。

| 角色 | token | 用途 |
| --- | --- | --- |
| 主文字 | `TF.settingsText` / `TF.settingsInk` | 标题、正文 |
| 次文字 | `TF.settingsTextSecondary` | 说明、副标题 |
| 三级文字 | `TF.settingsTextTertiary` | 占位、辅助信息（不用于关键信息） |
| 背景 | `TF.settingsBg` / `TF.settingsWindowBackground` | 窗口、分组底色 |
| 卡片 | `TF.settingsCard` / `TF.settingsCardAlt` | 设置分组、列表行 |
| 分隔/描边 | `TF.settingsBorder` | 1px 细线，不透明度 0.075 |
| 强调 | `TF.amber` / `TF.settingsAccentBlue` | 主操作、选中态、状态指示 |
| 录制 | `TF.recording` | 录制中状态 |
| 成功/警告/危险 | `TF.success` / `TF.settingsAccentAmber` / `TF.settingsAccentRed` | 仅状态，不做装饰 |

规则：

- 对比度：≤17pt 文字 ≥ 4.5:1；≥18pt 或粗体 ≥ 3:1（`accessibility.md › Vision`）。
- 不用颜色单独表意，必须搭配文字或图标。
- 强调色只给主操作和状态指示，同屏最多 1–2 个着色主操作（`buttons.md`）。

## 3. 字体

macOS 默认正文 13pt，最小 10pt（`typography.md › Ensuring legibility`）。
优先用系统语义字体，只有在需要固定大小时才用 `TF.Font.*`：

| 级别 | SwiftUI 语义 | 尺寸 | 用途 |
| --- | --- | --- | --- |
| 标题 | `.headline` | 13–17 | 页面/分组标题 |
| 正文 | `.body` | 13 | 默认正文、列表 |
| 辅助 | `.callout` / `.subheadline` | 12–13 | 说明文字 |
| 注释 | `.footnote` | 11 | 行内补充、时间戳 |
| 极小 | `.caption` / `.caption2` | 10–11 | 角标、徽章（不低于 10pt） |

禁止对 ≤11pt 文字使用 `.light` / `.thin` / `.ultralight`。

## 4. 间距

统一 4 的倍数，token 在 `TF.Spacing`：

| token | 值 | 用途 |
| --- | --- | --- |
| `spacingXS` | 4 | 图标与文字、行内元素 |
| `spacingSM` | 8 | 控件内边距、紧密堆叠 |
| `spacingMD` | 12 | 卡片内边距、表单行间距 |
| `spacingLG` | 16 | 分区间距、页面边距 |
| `spacingXL` | 24 | 页面大分区、弹层内边距 |
| `spacing2XL` | 32 | 空状态、向导页留白 |

页面容器左右边距 16–20，分组内边距 12，行内垂直边距 8。
同一层级的间距必须用同一个 token，不允许出现 9/10/11/14 这类“看着差不多”的数值。

## 5. 圆角

统一 `TF.Radius`，全部使用 `.continuous` 曲线：

| token | 值 | 用途 |
| --- | --- | --- |
| `radiusXS` | 4 | 标签、小徽章、进度条内条 |
| `radiusSM` | 6 | 小控件、分段按钮、输入框内嵌块 |
| `radiusMD` | 8 | 按钮、文本框、列表行、小卡片 |
| `radiusLG` | 10 | 卡片、设置分组 |
| `radiusXL` | 14 | 弹层、面板、浮窗 |
| `radius2XL` | 22 | 大卡片、欢迎页、全屏容器 |
| `radiusCapsule` | 999 | 胶囊按钮、悬浮条、开关 |

同心规则（`live-activities.md › Creating Live Activity layouts`）：内层圆角 =
外层圆角 − 内边距，且不小于 `radiusXS`。例如外层 14 的弹层、内边距 8，内层用 6。

旧代码里散落的 2 / 2.5 / 5 / 7 / 9 / 11 / 12 / 18 / 26 一律按下表归并：

| 旧值 | 归并到 |
| --- | --- |
| 2, 2.5, 4, 5 | `radiusXS` (4) |
| 6, 7 | `radiusSM` (6) |
| 8, 9 | `radiusMD` (8) |
| 10, 11, 12 | `radiusLG` (10) |
| 14, 16, 18 | `radiusXL` (14) |
| 22, 26 | `radius2XL` (22) |

比例圆角（图标、波形条，如 `size * 0.22`、`barWidth / 2`）保留计算式，但必须用
`TF.radius(for:…)` 或 `Capsule()` 表达。

## 6. 控件尺寸与点击区域

- macOS 默认控件 28×28pt，最小 20×20pt（`accessibility.md › Mobility`）。
- 点击热区不足 28pt 的按钮必须用 `.contentShape` 或外扩 padding 补齐热区。
- 悬浮条上的圆形控制：视觉 35pt，热区 ≥ 35pt。
- 列表行高 ≥ 28pt；可点击整行的区域用 `.contentShape(Rectangle())`。

## 7. 玻璃材质（拟态玻璃）

只用于功能层。实现统一走 `TF.Glass`：

- **Regular（默认）**：文字多、背景可能复杂的地方（悬浮条、气泡、面板）。
- **Clear**：仅用于叠在照片/视频等富媒体上的控件；亮背景时加 35% 黑色压暗层（`materials.md › Liquid Glass`）。
- 系统 API：macOS 26+ 用 `glassEffect(.regular, in:)`；低版本回退 `NSVisualEffectView`（`.hudWindow` + `.behindWindow`）。
- **对比度底层**：原生玻璃会采样宿主窗口背景，深色玻璃下垫 `TF.glassDarkContrastFloor`(0.52)，
  浅色玻璃下垫 `TF.glassLightContrastFloor`(0.45)，保证在任意宿主页面上文字可读。
  底层必须在玻璃**下面**，不能叠在玻璃上面或塞进 `Glass.tint`。
- **高光描边**：`TF.recordingNativeGlassRim(theme:strength:)` 用 `.plusLighter` 混合，不要画不透明描边。
- 玻璃表面文字保持单色（浅玻璃深字 / 深玻璃浅字），强调色只给状态点。
- **禁止**：玻璃套玻璃；在内容层卡片/列表行/窗口背景上用玻璃；在设置页用 `.ultraThinMaterial` 当卡片底色。
- Reduce Transparency 开启时退化为不透明 `TF.settingsCard` / `TF.floatingBackground`。

## 8. 阴影与层级

| 层级 | token | 用途 |
| --- | --- | --- |
| 浮起 | `TF.Shadow.float` | 悬浮条、气泡 |
| 弹层 | `TF.Shadow.panel` | sheet、popover、菜单 |
| 卡片 | `TF.Shadow.card` | 需要脱离背景的卡片（尽量不用，优先描边） |

阴影只用于功能层和需要脱离内容的卡片，不要给每个控件加阴影。

## 9. 动效

- 标准过渡：`TF.Motion.quick` 0.12s ease-out（悬停、按压、选中）。
- 面板出现/消失：`TF.Motion.panel` 0.08s ease-out（悬浮条等需要“立刻出现”的反馈），
  复杂弹层用 0.2s。
- 弹簧：`TF.springSnappy` / `TF.springGentle`，只用于位置和尺寸变化。
- 尊重 Reduce Motion：用 `@Environment(\.accessibilityReduceMotion)` 时把动画降为 `.none`。
- 动效不能是唯一的信息载体。

## 10. 无障碍检查表

- 文字随系统字号缩放（优先语义字体）；最大字号下布局不破。
- 图标按钮必须有 `.accessibilityLabel`，纯图标不单独表意。
- 键盘可达：设置窗口所有控件 Tab 可达，焦点环可见。
- Reduce Transparency / Increase Contrast 有明确回退。
- 命中区域 ≥ 28pt（macOS）。

## 11. 与代码的对应

- token 定义：`Sources/Type4Me/UI/DesignSystem.swift`
- 按钮样式：`Sources/Type4Me/UI/TFButtonStyles.swift`
- 卡片/分组辅助：`Sources/Type4Me/UI/Settings/SettingsCardHelpers.swift`
- 玻璃材质实现：`Sources/Type4Me/UI/FloatingBar/VisualEffectBlur.swift`、`FloatingBarView.swift` 中的 `RecordingGlassSurface`
