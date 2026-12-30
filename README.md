<a id="zh-cn"></a>

<p align="center">
  <b>简体中文</b> · <a href="#english">English</a>
</p>

<p align="center">
  <img src="docs/images/type4u-icon.png" width="116" height="116" alt="Type4U App Icon" />
</p>

<h1 align="center">Type4U</h1>

<p align="center">
  <strong>原生 macOS 极速语音输入与桌面操控中枢 · 微内核插件体系 · Skydive 级桌面操控 · 刘海灵动岛 · 零延迟旁路声纹</strong>
</p>

<p align="center">
  <a href="https://github.com/code-lixm/type4u/releases/latest"><img src="https://img.shields.io/github/v/release/code-lixm/type4u?label=%E7%89%88%E6%9C%AC&color=0071EC&style=flat-square" alt="最新版本" /></a>
  <a href="https://github.com/code-lixm/type4u/actions/workflows/release.yml"><img src="https://img.shields.io/github/actions/workflow/status/code-lixm/type4u/release.yml?label=%E8%87%AA%E5%8A%A8%E5%8F%91%E5%B8%83&style=flat-square" alt="自动发布" /></a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20Universal-111827?style=flat-square" alt="macOS 14+ Universal" />
  <img src="https://img.shields.io/badge/Swift-Native%20AppKit%20%2B%20SwiftUI-F05138?style=flat-square" alt="Swift Native" />
  <img src="https://img.shields.io/badge/Architecture-Microkernel%20%2B%20Plugins-0071EC?style=flat-square" alt="Microkernel Plugins" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-16A34A?style=flat-square" alt="MIT License" /></a>
</p>

<p align="center">
  <img src="docs/images/hero-showcase.jpg" width="100%" alt="Type4U — Native macOS Voice Input & Desktop Control · Built for Speed" />
</p>

**Type4U** 是一款开源、隐私优先、极致低延迟的原生 macOS 语音输入与语音桌面操控工具，由 [code-lixm/type4u](https://github.com/code-lixm/type4u) 独立演进并自 **`v1.0.0`** 正式开启全新版本线（项目最初演进自 [joewongjc/type4me](https://github.com/joewongjc/type4me)，感谢原作者 [@joewongjc](https://github.com/joewongjc) 与社区贡献者的奠基工作）。

Type4U 不再只是“按住说话把字打出来”的语音输入法——它在保留 ~18 MB 极简原生 Swift 主包的前提下，重构为 **「纯 Swift 实时微内核 + 跨语言外部进程插件 + Skydive 级 macOS 桌面引导/操控」** 架构，让你的声音既能以亚秒级速度写出精准文字，也能在屏幕上实时画框指路、受护栏保护地操控任意 macOS 软件。

---

## 动态工作流演示

<p align="center">
  <img src="docs/images/demo-workflow.svg" width="100%" alt="Type4U End-to-End Voice Pipeline Demo" />
</p>

<p align="center">
  <img src="docs/images/feature-bento.jpg" width="100%" alt="Type4U Core Highlights — Bypass Voiceprint, Inline Revision, 60Hz Motion, Single-Layer UI" />
</p>

---

## 我们现在有哪些新特性可以直接使用？

### 1. 微内核插件体系（`Type4UPluginCore` + 外部进程宿主机）
- **7 大内置插件统一治理**：零延迟旁路声纹、单次 LLM 语义改口、遗忘曲线热词记忆、按应用自动切模式、无输入框语音速记箱、18 项原生 Mac 操作、Skydive 桌面操控均已收口到统一 `PluginHost` 与「插件中心」，支持热启停与权限透明展示。
- **跨语言外部进程插件（`stdio` JSON-RPC 2.0）**：在 `~/Library/Application Support/Type4Me/plugins/` 放入任意包含 `manifest.json` 的外部插件目录（Swift / Rust / Go / Python / Blood 均可），支持本地目录一键导入、SHA-256 校验、崩溃隔离与最小权限白名单拦截。
- **零主包膨胀原则**：重型本地识别引擎与模型不再强制打包进主 App，主包始终维持 ~18 MB 极速纯 Swift 形态。

### 2. Skydive 级 macOS 桌面指路与受控操控（AX 优先 + VLM 多模态看图）
- **Guide 指路模式（零风险）**：不接管鼠标，分析前台窗口后直接在全屏鼠标穿透浮层上绘制电光蓝高亮框与编号步骤气泡，按 `Fn` 问「这个界面里的导出按钮在哪」即可秒指。
- **Act 受控实操模式**：在 AX 控件树（`e1..e64`）精确点击、滚动、输入与热键操作之间闭环执行；遇到 Electron、Canvas 或 WebView 等 AX 稀疏窗口时自动附带窗口 JPEG 截图，经由已配置的 VLM（Gemini / Claude / OpenAI / Magpie / Ollama）返回归一化 `visual_box` 精准映射屏幕坐标。
- **内核级安全底线 & 语音中途转向**：密码框（`AXSecureTextField`）与钥匙串/密码管理器由内核永久拒绝；删除、支付、发送邮件、终端按回车触发高危确认门禁；按 `Esc` 或物理移动鼠标立即触发硬急停；任务运行中随时按 `Fn` 语音插话纠偏、说「确认」放行或说「停」立即终止。

### 3. MacBook 物理刘海「灵动岛」模式 & 控制中心风格菜单栏
- **物理刘海无缝融合**：自动读取 MacBook 内建屏物理刘海尺寸（`safeAreaInsets.top` 与左右辅助区），纯黑灵动岛直接从硬件刘海延展展开沉浸式 3D 光柱与实时字幕；焦点切到外接显示器时自动优雅降级为顶部居中悬浮胶囊。
- **听写 + Skydive 双态 HUD**：桌面操控运行时灵动岛保持顶部展开，实时播报当前步骤，并常驻红色「急停」与高危「放行 / 拒绝」按钮。
- **Apple 控制中心风格顶部菜单栏**：升级为 `.menuBarExtraStyle(.window)` 弹窗——顶部状态与一键听写/急停、2×2 高频磁贴（声纹过滤 / 说完改口 / 深夜轻声 / 灵动岛）、麦克风与引擎当前生效胶囊速查、4 格常用入口直达，告别冗长灰菜单。

### 4. Telegram `TinyASR` 外部本地插件（原生 Apple Silicon M1+ NEON）
- **35.5 MB 超轻离线识别**：通过 [`scripts/build-tinyasr-plugin.sh`](scripts/build-tinyasr-plugin.sh) 编译独立 `1.3 MB` Rust `stdio` 插件并安装到外部插件目录，零 Python 依赖、内存仅 ~120 MB、原生 ARM64 NEON 加速（Apple M1 及以上开箱即跑）。
- **直连遗忘曲线 Top 32 热词偏置**：每次录音自动从 `HotwordMemoryStore` 与用户词库中过滤噪音词并精选 Top 32 活跃专有名词，注入 TinyASR 的 Aho-Corasick `ContextGraph` 进行原生声学偏置。
- **云端 + 离线随时切换**：继续支持火山引擎（豆包 2.0）、Soniox、DeepSeek、OpenAI、百炼、腾讯云、Apple Speech 等 20+ 识别引擎，在控制中心菜单栏一键切换。

### 5. 零延迟旁路声纹过滤（2 秒分段窗口 + 混合人声精准剥离）
- **0ms 直通 ASR，零额外出字延迟**：PCM 音频边录边直接送入 ASR 实时出字，不在流式链路中卡住等 ONNX 推理。
- **2 秒滑动窗口分段校验**：超过 2.6 秒的录音按 2 秒窗口逐段比对 CAM++ 声纹向量——纯他人/视频声音直接整段静音拦截；若同一段录音里混入了「本人说话 + 旁人/视频插入」，自动仅保留本人通过的语音窗口重新转写，精准剔除他人混入内容。
- **150 字自动校准 & 旧档案自动升级**：以样本两两相似度中位数自动定阈（安全下限 `0.42`），旧低阈值档案加载时自动升级，免手调。

### 6. 单次 LLM 语义改口（终端绝对安全）
- **复用录音键自然改口**：注字后 60 秒内直接按录音键说「改成 `main` 分支」「不是测试是测纸」「撤销」，直接在同一次智能感知 LLM 请求内判定 `dictate / revise / undo`，无需额外分类模型或第二套快捷键。
- **终端零 `Cmd+A` 事故**：对 Rex、Terminal、iTerm2、Warp、Ghostty 等终端严格禁用 `Cmd+A` 全选覆盖，自动计算最小公共前缀，只发送最少次数 `Backspace + Cmd+V` 局部替换后缀，并在历史页原地呈现**红删蓝增 Diff**。

### 7. 60Hz 沉浸式 3D 音轨波形、原生弹簧动效与高定单层 UI
- **沉浸式全胶囊暗明 3D 波形**：波形 `Canvas` 铺满整个胶囊玻璃（消除内部矩形接缝），真正做到**右进左出能量传输**——静音段极细极暗（`1.25pt` 微点、光晕归零），开口瞬间从右侧点燃深蓝 → 电光青 → 冰白高光柱与双相 3D 景深丝带。
- **原生渲染层弹簧进退场**：`CASpringAnimation`（`stiffness: 340, damping: 24`）微幅上浮展开，主线程注入文字时零掉帧。
- **单行一体化顶栏 + 60fps 虚拟化词库**：6 枚紧凑顶栏模块（首页 / 听写 / 词库 / 历史 / 引擎 / 插件）、统一浅灰画布 + 纯白卡片栅格；词库重构为原生 `LazyVGrid`（数千词 60fps 丝滑无悬停抖动），内置分类分桶筛选、异常噪音词一键体检清理、多选批量删除与一键转拼音片段。

### 8. 5 项重度效率增强 & 全链路睡眠自愈
- **按前台应用自动切模式**：只按一个 `Fn` 键，根据当前 App（指定应用优先于场景分类）自动套用对应模式。
- **无输入框语音速记箱**：光标未聚焦输入框时自动收入首页「速记箱」卡片，不怕下次 `Cmd+C` 覆盖。
- **动态变量语音宏**：片段替换支持 `{date}`、`{time}`、`{datetime}`、`{weekday}`、`{clipboard}`、`{uuid}` 动态展开。
- **静音虚拟麦 600ms 自动回退 & 一键拉黑**：虚拟/遥控器麦克风 600ms 无信号自动无缝切内置麦，支持永久拉黑故障设备；首页内嵌实时电平微表。
- **深夜轻声模式（Whisper Boost）**：2.4x `tanh` 软削波增益 + 下调起音与声纹门限，夜深轻声也能稳准识别。
- **全链路自愈与看门狗**：`SystemLifecycleResilience` 监听 `willSleep` / `didWake` / `screensDidWake` / `NWPathMonitor`，自动恢复音量、`CGEventTap` 热键监听与预热连接；内置 22 秒 `ProcessingStallWatchdog` 彻底告别卡死。

---

## 我们改了什么？（Type4U `v1.0.0` vs 上游 Type4Me 全维度对比）

| 维度 | 上游 Type4Me | Type4U `v1.0.0` 改良与创新 | 实际体验与性能收益 |
| --- | --- | --- | --- |
| **系统架构** | 单体条件编译（pure / local 双分裂包） | **微内核 `Type4UPluginCore` + 外部 `stdio` JSON-RPC 2.0 宿主机 + 7 内置插件** | 主包锁死 ~18 MB，重型引擎/模型外置隔离、崩溃不拖垮热键 |
| **桌面操控** | 仅固定 18 条简单 AppleScript | **Skydive 桌面插件（Guide 穿透指路 + Act 受控实操 + VLM 看图 + 语音转向）** | AX 优先 `<15ms` 零漂移，画布自动看图，密码框永拒 + `Esc` 急停 |
| **声纹过滤** | 无 | **零延迟旁路 CAM++（2s 分段窗口混合人声剥离 + 150 字中位数校准）** | **0ms** 额外延迟，自动剔除同段录音中混入的视频/旁人声音 |
| **说完即改口** | 需独立改口键，终端易 `Cmd+A` 误覆 | **同一次智能感知 LLM 内联语义改口 + 终端最小退格补丁 + 原地红蓝 Diff** | 零二次 LLM 耗时、**0 终端全选事故**、改口结果直喂热词记忆 |
| **Prompt 与效率** | ~3,100 字单 `user` 消息（~1,970 tokens），未识别现代 AI 工具 | **静态规则拆分进 `system`（Prefix Cache）瘦身 >55% + 补齐 Rex / T3 Code / Cursor / Claude / Warp** | Input Tokens 砍半、TTFT 明显下降、技术词与拼读还原更准 |
| **本地离线 ASR** | 仅 ~720 MB / 8 GB RAM 重型 Python 方案 | **新增 Telegram `TinyASR` 外部插件（35.5 MB / ~120 MB RAM / M1+ NEON / Top 32 热词偏置）** | 零 Python、不打进主包、M1 极速离线流式识别 |
| **浮窗与灵动岛** | 仅底部浮条、7.7Hz 2pt 粗柱、线性缩放 | **MacBook 物理刘海灵动岛 HUD + 60Hz 全胶囊暗明 3D 波形 + `CASpringAnimation`** | 不挡输入框、静音极暗开口即亮、渲染层动画零掉帧 |
| **菜单栏与设置 UI** | 17 项平铺系统灰菜单 + 侧栏多层嵌套 + 非惰性词云卡顿 | **Control Center 弹窗菜单栏 + 52pt 单行 6 模块顶栏 + 纯白卡片 + 60fps 虚拟化词库与一键体检** | 高频开关一屏触达，2,400+ 热词零卡顿，一键清噪音词 |
| **热路径延迟** | 每次逐条算 ICU 拼音、200ms 音频包、极短句仍走 LLM | **整句拼音缓存（`<2ms`）、100ms 火山发包、极短确认词直出、松键并行抓上下文** | 停录到文字落屏端到端压低数百毫秒 |
| **稳定性与自愈** | 休眠/切网/故障虚拟麦常需手动处理 | **睡眠/唤醒 `CGEventTap` 自愈 + `NWPathMonitor` 切网重预热 + 虚拟麦 600ms 回退拉黑 + 22s 看门狗** | 合盖醒来秒用、永不卡在「处理中」、告别音量卡 10% |

---

## 我们做得最好的地方在哪里？

1. **热路径死守零阻塞**：任何会影响「按住 `Fn` → 边说边出字 → 松手落屏」毫秒级体验的重计算，全部移出主链路——声纹走旁路并行、Prompt 静态前缀固定命中缓存、拼音整句只算一次、重型离线引擎外置常驻进程池。
2. **克制而有质感的原生 macOS 工艺**：不套 Electron、不堆花哨低效动画；用纯 Swift + AppKit + Core Animation 渲染层弹簧 + 4 层 GPU 合成 `Canvas` 3D 波形 + 物理刘海灵动岛 + 控制中心弹窗，让工具拥有原生系统级的手感与审美。
3. **安全与权限边界写死在微内核**：所有插件（哪怕是内置插件）统一过 `PluginCapabilityAuthorizer` 最小权限门禁；不装看屏插件永不弹录屏授权；Skydive 操控的密码框拦截、高危确认、`Esc`/移鼠硬急停全由内核强制执行。
4. **面向真实重度场景打磨细节**：针对开发者高频使用的终端（Rex / iTerm2 / Warp / Ghostty）与 AI IDE（T3 Code / Cursor / Claude）做专属场景分类与防 `Cmd+A` 退格替换，针对国内网络默认支持 `hf-mirror` 与代理绕过，针对真实多人环境做 2 秒分段人声剥离。

---

## 快速安装与使用

### 1. 直接下载安装包
前往 **[GitHub Releases](https://github.com/code-lixm/type4u/releases)** 下载最新版 `Type4U-v1.0.0-cloud.dmg`（Apple Silicon + Intel 通用，需 macOS 14+），拖入「应用程序」后按引导授予**麦克风**与**辅助功能**权限即可使用。

> 若下载的是未经 Apple 公证的开源社区构建，首次打开右键点击 App 选择「打开」，或在终端执行：
> ```bash
> xattr -cr /Applications/Type4U.app
> ```

### 2. 可选：一键安装 Telegram `TinyASR` 外部本地插件
需本机已安装 Rust (`cargo`)，单核低负载编译且不污染主程序：
```bash
CARGO_BUILD_JOBS=1 bash scripts/build-tinyasr-plugin.sh
```
安装完成后会在 `~/Library/Application Support/Type4Me/plugins/org.telegram.tinyasr/` 生成独立插件，可在「引擎 → 模型 → 本地」或顶部控制中心直接切换使用。

### 3. 从源码构建（单核低负载，不占满 CPU）
```bash
git clone https://github.com/code-lixm/type4u.git
cd type4u

# 单核运行核心单元测试
nice -n 10 swift test -j 1

# 单核编译并打包 Universal App（默认版本 1.0.0）
nice -n 10 env SWIFT_BUILD_JOBS=1 APP_VERSION=1.0.0 VARIANT=cloud ARCH=universal bash scripts/package-app.sh
```

---

## GitHub Actions 自动发布 Release（`v1.0.0+`）

仓库已配置 **[`.github/workflows/release.yml`](.github/workflows/release.yml)**，支持两种全自动发布方式：

1. **推送版本 Tag 自动触发**：
   ```bash
   git tag v1.0.0
   git push origin v1.0.0
   ```
2. **GitHub 网页手动触发**：进入仓库 **Actions → Release Type4U → Run workflow**，填入版本号（如 `1.0.0`）一键发布。

流水线会自动在 `macos-15` 上跑核心 Swift 测试、编译 Universal 通用包，生成 `Type4U-v{version}-cloud.dmg`、`Type4U-v{version}-cloud.zip` 与 `SHA256SUMS.txt` 并自动发布至 GitHub Releases；如配置了 Apple Developer ID Secrets（`APPLE_CERTIFICATE_P12`、`APPLE_CERTIFICATE_PASSWORD`、`APPLE_NOTARY_APPLE_ID`、`APPLE_NOTARY_TEAM_ID`、`APPLE_NOTARY_PASSWORD`），将自动完成签名与 Apple 公证。

---

## 致谢与许可证

- **上游项目**：[joewongjc/type4me](https://github.com/joewongjc/type4me) — 衷心感谢原作者 [@joewongjc](https://github.com/joewongjc) 与社区贡献者奠定的优秀基础。
- **开源生态**：[Telegram TinyASR](https://github.com/dkaraush/tinyasr) · [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) · [SenseVoice](https://github.com/FunAudioLLM/SenseVoice) · [Qwen3-ASR](https://github.com/QwenLM/Qwen3-ASR)
- **许可证**：[MIT License](LICENSE)

<br />

---

<a id="english"></a>

<p align="center">
  <a href="#zh-cn">简体中文</a> · <b>English</b>
</p>

<p align="center">
  <img src="docs/images/type4u-icon.png" width="112" height="112" alt="Type4U App Icon" />
</p>

<h1 align="center">Type4U</h1>

<p align="center">
  <strong>Native macOS Voice Input &amp; Desktop Control Hub · Microkernel Plugins · Skydive Desktop Agent · Dynamic Island HUD · Zero-Latency Voiceprint</strong>
</p>

<p align="center">
  <a href="https://github.com/code-lixm/type4u/releases/latest"><img src="https://img.shields.io/github/v/release/code-lixm/type4u?label=release&color=0071EC&style=flat-square" alt="Latest release" /></a>
  <a href="https://github.com/code-lixm/type4u/actions/workflows/release.yml"><img src="https://img.shields.io/github/actions/workflow/status/code-lixm/type4u/release.yml?label=release%20CI&style=flat-square" alt="Release CI" /></a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20Universal-111827?style=flat-square" alt="macOS 14+ Universal" />
  <img src="https://img.shields.io/badge/Swift-Native%20AppKit%20%2B%20SwiftUI-F05138?style=flat-square" alt="Swift Native" />
  <img src="https://img.shields.io/badge/Architecture-Microkernel%20%2B%20Plugins-0071EC?style=flat-square" alt="Microkernel Plugins" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-16A34A?style=flat-square" alt="MIT License" /></a>
</p>

<p align="center">
  <img src="docs/images/hero-showcase.jpg" width="100%" alt="Type4U — Native macOS Voice Input & Desktop Control" />
</p>

**Type4U** is an open-source, privacy-first, ultra-low-latency native macOS voice input and voice-driven desktop control app maintained independently at [code-lixm/type4u](https://github.com/code-lixm/type4u) starting at **`v1.0.0`** (originally evolved from [joewongjc/type4me](https://github.com/joewongjc/type4me) — huge thanks to [@joewongjc](https://github.com/joewongjc) and all upstream contributors).

Keeping its core Swift app bundle sleek at **~18 MB**, Type4U evolves beyond a dictation utility into a **Real-Time Microkernel + Out-of-Process Plugin Host + Skydive-Grade macOS Desktop Guide & Control Hub** — letting your voice type with sub-second precision, highlight controls live on screen, or operate any macOS app safely under kernel guardrails.

---

## Interactive Workflow & Highlights

<p align="center">
  <img src="docs/images/demo-workflow.svg" width="100%" alt="Type4U End-to-End Voice Pipeline Demo" />
</p>

<p align="center">
  <img src="docs/images/feature-bento.jpg" width="100%" alt="Type4U Core Highlights — Bypass Voiceprint, Inline Revision, 60Hz Motion, Single-Layer UI" />
</p>

---

## Ready-to-Use Features Today

### 1. Microkernel Plugin System (`Type4UPluginCore` + Out-of-Process Host)
- **7 Built-in Plugins Unified Under One Host**: Bypass Voiceprint, Inline Semantic Revision, Forgetting-Curve Hotword Memory, Auto-Mode by App, Voice Scratchpad Inbox, 18 Native Mac Actions, and Skydive Desktop Control all run on the same `PluginManifest` and least-privilege `PluginCapabilityAuthorizer`.
- **Cross-Language External `stdio` JSON-RPC 2.0 Plugins**: Drop any plugin folder with a `manifest.json` (written in Swift, Rust, Go, Python, or Blood) into `~/Library/Application Support/Type4Me/plugins/` or import it from the Plugins Center with SHA-256 verification, process isolation, and permission enforcement.
- **Zero Bundle Bloat**: Heavy local ASR engines and speaker models stay outside the ~18 MB native app bundle and load on demand.

### 2. Skydive-Grade macOS Desktop Guide & Guarded Control (AX-First + VLM Vision)
- **Guide Mode (Zero-Risk On-Screen Pointer)**: Never hijacks your mouse; inspects the frontmost app and renders click-through cobalt highlight boxes and numbered callouts directly over any macOS window.
- **Act Mode (Guarded Multi-Step Execution)**: Resolves exact Accessibility tree tokens (`e1..e64`) first for drift-free clicks, scrolling, typing, and shortcuts; automatically attaches a window JPEG screenshot whenever the AX tree is sparse (Electron, Canvas, WebView) so your configured VLM (Gemini / Claude / OpenAI / Magpie / Ollama) returns a normalized `visual_box` mapped to exact screen coordinates.
- **Unbypassable Kernel Safety & Live Voice Steering**: `AXSecureTextField` password inputs and Keychain/password managers are permanently blocked at the kernel layer; destructive buttons, payments, email send, and terminal Return pause for confirmation; pressing `Esc` or moving the physical mouse trips an instant hard kill-switch; hold `Fn` mid-run to steer, approve, or abort by voice.

### 3. MacBook Physical-Notch Dynamic Island HUD & Control Center Menu Bar
- **Seamless Hardware Notch Fusion**: Reads `safeAreaInsets.top` and auxiliary top areas on MacBook Pro displays to expand a sleek black Dynamic Island directly out of the physical notch with our 3D wave and live captions; automatically adapts into a top-center floating pill on external monitors.
- **Dual-Mode Dictation + Skydive HUD**: Stays expanded while Skydive runs, surfacing live step status alongside instant red **Stop** and high-risk **Allow / Deny** controls.
- **Control Center-Style Menu Bar Popover**: Replaced the legacy flat 17-item menu with a crisp `.menuBarExtraStyle(.window)` Control Center featuring a live status header, 2×2 quick toggle tiles (**Voiceprint / Voice Revise / Whisper Boost / Dynamic Island**), inline Mic/ASR/LLM pills, and 4 quick-jump workspace tiles.

### 4. Telegram `TinyASR` External Local Plugin (Apple M1+ NEON)
- **35.5 MB Zero-Python Offline Streaming ASR**: [`scripts/build-tinyasr-plugin.sh`](scripts/build-tinyasr-plugin.sh) compiles a `1.3 MB` native Apple Silicon Rust `stdio` plugin (`org.telegram.tinyasr`, ~120 MB RAM, standard ARM64 NEON compatible with M1 and newer) kept cleanly outside the main app bundle.
- **Top 32 Hotword Context Biasing**: Automatically selects the highest-weight non-noisy entries from Type4U's forgetting-curve `HotwordMemoryStore` and user hotwords to feed TinyASR's Aho-Corasick `ContextGraph`.
- **Switch Cloud & Local Anytime**: Alongside 20+ cloud/local providers (Volcengine 2.0, Soniox, DeepSeek, OpenAI, Bailian, Tencent, Apple Speech, etc.), selectable right from the Control Center.

### 5. Zero-Latency Bypass Voiceprint (2s Windowed Mixed-Speaker Isolation)
- **0ms Added ASR Latency**: Audio streams straight to ASR with zero buffering lag while PCM is tapped in parallel.
- **2-Second Sliding-Window Speaker Isolation**: Utterances `>= 2.6s` are verified in 2s windows against CAM++ embeddings — pure impostor/TV audio is dropped cleanly, while mixed recordings (owner + background speaker/video) automatically isolate only the owner's speech windows and re-transcribe them cleanly.
- **Auto-Calibrated & Self-Upgrading**: 150-character guided enrollment calibrates via pairwise median similarity (`0.42` floor), and legacy low-threshold profiles are automatically upgraded on load.

### 6. Single-Call Semantic Revision (Terminal-Safe)
- **Reuse Your Dictation Hotkey**: Within 60 seconds after text injection, hold `Fn` and naturally say *"change that to main"*, *"not test, text"*, or *"undo"* — resolved inside the same IntelliSense LLM call (`dictate / revise / undo`) with zero extra round trips.
- **Zero `Cmd+A` Terminal Accidents**: Never sends Select-All to Rex, Terminal, iTerm2, Warp, or Ghostty; computes the minimal common prefix and applies exact `Backspace + Cmd+V` suffix patches, rendering in-place red/blue diffs in History.

### 7. 60Hz Immersive 3D Waveform, Native Spring Motion & Unified Single-Layer UI
- **Full-Capsule Dark↔Bright 3D Waveform**: Spans the entire capsule edge-to-edge (zero inner box seam) with true right-to-left acoustic transport — silent tracks collapse to calm `1.25pt` dim dots while speech ignites cobalt-to-ice-white cylindrical filaments and dual helical 3D ribbons.
- **Render-Server `CASpringAnimation` & Unified 52pt Toolbar**: Silky spring entrance/exit that never drops frames during paste; single-row 6-module toolbar (`Home / Dictation / Vocabulary / History / Engines / Plugins`), pure white cards on soft gray canvas, and a **60fps virtualized `LazyVGrid` Vocabulary Manager** with category buckets, 1-click noisy-entry cleanup, bulk delete, and hotword-to-pinyin-snippet conversion.

### 8. 5 Productivity Upgrades & Full Sleep/Wake/Network Self-Healing
- **Auto-Mode by App**, **Voice Scratchpad Inbox** (captures dictations made outside text fields), **Dynamic Snippet Macros** (`{date}`, `{time}`, `{datetime}`, `{weekday}`, `{clipboard}`, `{uuid}`), **600ms Silent Virtual-Mic Auto-Fallback & Permanent Blacklist** (plus Home live 4-bar mic meter), and **Whisper Boost** (`2.4x` `tanh` soft-clipped quiet-room gain).
- **Resilience Built In**: `SystemLifecycleResilience` heals `CGEventTap` hotkeys, audio device topology, system volume, and pre-warmed ASR/LLM connections across sleep/wake and Wi-Fi/VPN changes (`NWPathMonitor`), backed by a 22-second `ProcessingStallWatchdog`.

---

## What Changed? (Type4U `v1.0.0` vs Upstream Type4Me)

| Area | Upstream Type4Me | Type4U `v1.0.0` | Real-World Gain |
| --- | --- | --- | --- |
| **Architecture** | Monolithic compile-time variants (`pure` / `local`) | **`Type4UPluginCore` microkernel + external `stdio` JSON-RPC 2.0 host + 7 built-in plugins** | ~18 MB core bundle; isolated out-of-process engines & models |
| **Desktop Control** | 18 fixed AppleScript actions | **Skydive Desktop Plugin (Guide overlays + Guarded Act + VLM vision + Live Voice Steering)** | `<15ms` AX targeting, VLM canvas fallback, kernel safety & `Esc` kill-switch |
| **Voiceprint Gate** | Not available | **0ms bypass CAM++ with 2s windowed mixed-speaker isolation & median auto-calibration** | Zero streaming lag; strips background/video voices even mid-recording |
| **Spoken Revision** | Dedicated hotkey; fragile in terminals | **Single-call inline semantic revision + terminal-safe minimal Backspace patch + in-place diffs** | Zero extra LLM call, zero `Cmd+A` terminal wipes |
| **LLM Prompting** | ~3,100-char single `user` prompt (~1,970 tokens) | **Prefix-cached `system`/`user` split (-55% static size) + Rex/T3 Code/Cursor/Claude/Warp detection** | Half the input tokens, faster TTFT, sharper technical spelling |
| **Offline Local ASR** | ~720 MB / ~8 GB RAM Python bundle | **External Telegram `TinyASR` plugin (35.5 MB / ~120 MB RAM / M1+ NEON / Top 32 hotwords)** | Zero Python, zero app-bundle bloat, fast local streaming |
| **HUD & Motion** | Bottom bar only; 7.7Hz 2pt bars; linear zoom | **MacBook Notch Dynamic Island + 60Hz full-capsule 3D wave + `CASpringAnimation`** | Never blocks bottom inputs; crisp dark/bright contrast; silky 60Hz |
| **Menu Bar & UI** | Flat 17-item menu; nested sidebar; non-lazy chip reflow | **Control Center popover + 52pt 6-module toolbar + white cards + 60fps `LazyVGrid` vocabulary** | One-click toggles, zero hover reflow across 2,400+ words |
| **Hot-Path Latency** | Per-rule ICU pinyin; 200ms audio chunks | **Cached sentence pinyin (`<2ms`), 100ms Volc chunks, zero-LLM fast path, parallel context capture** | Noticeably faster stop-to-paste turnaround |
| **Resilience** | Manual recovery after sleep / silent virtual mics | **Sleep/Wake `CGEventTap` & audio self-heal + `NWPathMonitor` + mic blacklist + 22s watchdog** | Instant response after lid open; never wedges in Processing |

---

## Why Type4U Stands Out

1. **Zero-Compromise Hot Path**: Every millisecond between pressing `Fn`, seeing live words, and landing final text is fiercely protected — bypass voiceprint, prefix-cached system prompts, cached sentence pinyin (`<2ms`), and warm out-of-process pools keep dictation instantaneous.
2. **Native macOS Craftsmanship**: Pure Swift AppKit + SwiftUI with Core Animation spring physics, 4-layer GPU-composited 3D waveforms, physical-notch Dynamic Island fusion, and a Control Center popover — zero Electron weight.
3. **Kernel-Enforced Security**: Least-privilege permission checks govern every plugin call; Screen Recording is never requested unless you opt in; password-field blocking, destructive confirmations, and `Esc`/mouse emergency stop are enforced directly inside the Host Kernel.
4. **Built for Real Developer Workflows**: First-class awareness for Rex, T3 Code, Cursor, Claude, Warp, and Ghostty; terminal-safe suffix patching; single-core low-CPU test/build support; and real-world mixed-speaker audio isolation.

---

## Quick Start & Automated Releases (`v1.0.0+`)

### Install Prebuilt Universal App
Download `Type4U-v1.0.0-cloud.dmg` from **[GitHub Releases](https://github.com/code-lixm/type4u/releases)** (macOS 14+, Apple Silicon & Intel), drag to Applications, and grant **Microphone** and **Accessibility** permissions.

### Optional: Build & Install the External `TinyASR` Plugin
```bash
CARGO_BUILD_JOBS=1 bash scripts/build-tinyasr-plugin.sh
```

### Build & Test from Source (Single-Core Friendly)
```bash
git clone https://github.com/code-lixm/type4u.git
cd type4u
nice -n 10 swift test -j 1
nice -n 10 env SWIFT_BUILD_JOBS=1 APP_VERSION=1.0.0 VARIANT=cloud ARCH=universal bash scripts/package-app.sh
```

### Automated GitHub Releases
Push a version tag (`git tag v1.0.0 && git push origin v1.0.0`) or run **Actions → Release Type4U → Run workflow** to automatically test, build the Universal macOS app, package `Type4U-v1.0.0-cloud.dmg` + `.zip` + `SHA256SUMS.txt`, and publish a GitHub Release (with automatic Developer ID signing & Apple notarization when Apple secrets are configured).

---

## Credits & License

- **Upstream**: [joewongjc/type4me](https://github.com/joewongjc/type4me) — deep appreciation to [@joewongjc](https://github.com/joewongjc) and all upstream contributors.
- **Open-Source Ecosystem**: [Telegram TinyASR](https://github.com/dkaraush/tinyasr) · [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) · [SenseVoice](https://github.com/FunAudioLLM/SenseVoice) · [Qwen3-ASR](https://github.com/QwenLM/Qwen3-ASR)
- **License**: [MIT License](LICENSE)
