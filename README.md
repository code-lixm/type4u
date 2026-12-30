<a id="zh-cn"></a>

<p align="center">
  <b>简体中文</b> · <a href="#english">English</a>
</p>

<p align="center">
  <img src="docs/images/type4me_icon.png" width="112" height="112" alt="Type4U App Icon" />
</p>

<h1 align="center">Type4U</h1>

<p align="center">
  <strong>为极致丝滑而生的原生 macOS 语音输入法 · 零延迟旁路声纹 · 终端安全语义改口 · 60Hz 流动波形</strong>
</p>

<p align="center">
  <a href="https://github.com/code-lixm/type4u/releases/latest"><img src="https://img.shields.io/github/v/release/code-lixm/type4u?label=%E7%89%88%E6%9C%AC&color=0071EC&style=flat-square" alt="最新版本" /></a>
  <a href="https://github.com/code-lixm/type4u/actions/workflows/release.yml"><img src="https://img.shields.io/github/actions/workflow/status/code-lixm/type4u/release.yml?label=%E8%87%AA%E5%8A%A8%E5%8F%91%E5%B8%83&style=flat-square" alt="自动发布" /></a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20Universal-111827?style=flat-square" alt="macOS 14+ Universal" />
  <img src="https://img.shields.io/badge/Swift-Native%20AppKit%20%2B%20SwiftUI-F05138?style=flat-square" alt="Swift Native" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-16A34A?style=flat-square" alt="MIT License" /></a>
</p>

<p align="center">
  <img src="docs/images/hero-showcase.jpg" width="100%" alt="Type4U — Native macOS Voice Input · Built for Speed" />
</p>

**Type4U** 是一款开源、隐私优先、极致低延迟的原生 macOS 语音输入法，演化自 [joewongjc/type4me](https://github.com/joewongjc/type4me)（感谢原作者 [@joewongjc](https://github.com/joewongjc) 与所有贡献者的开创性工作）。  
在继承上游多引擎 ASR/LLM 自由切换、本地历史与多端同步的基础上，**Type4U 围绕「0 阻塞出字、高准度旁路声纹、终端安全的语义改口、单层原生 macOS 界面与 60Hz 丝滑手感」做了全面重构，并以 `v1.0.0` 开启独立演进。**

---

## 动态工作流演示

<p align="center">
  <img src="docs/images/demo-workflow.svg" width="100%" alt="Type4U End-to-End Voice Pipeline Demo" />
</p>

> 1. **按住 `Fn` 说话**：原生 `CASpringAnimation` 浮现，1.5pt 超细高密波形以 60Hz 随声流动；系统音量在 120ms 起音后自动降至 10%，音频 **0ms 直通 ASR** 秒出字，同时在后台旁路完成本人声纹校验。  
> 2. **说完直接改口**：无需选中文字、无需额外切模式，再按一次录音键说「是 `main`，不是麦子的麦」——同一次智能感知 LLM 调用即可识别改口意图；在终端里走**最小公共前缀退格 + 粘贴替换**（绝不发送 `Cmd+A` 全选终端上下文），历史记录原地以**红删蓝增 Diff** 展示，同时喂给遗忘曲线热词记忆。  
> 3. **前缀缓存 + 睡眠自愈**：静态 Prompt 固定进 `system` 命中上游 Prefix Cache（Prompt 体积缩减 >55%）；合盖休眠、开盖唤醒或切换 Wi-Fi/VPN 后，热键事件监听、音频管线与 ASR/LLM 连接全自动自愈。

---

## 核心特色全景

<p align="center">
  <img src="docs/images/feature-bento.jpg" width="100%" alt="Type4U Core Highlights — Bypass Voiceprint, Inline Revision, 60Hz Motion, Single-Layer UI" />
</p>

---

## Type4U 相对 Type4Me 改良了什么？

| 维度 | 上游 Type4Me | Type4U `v1.0.0` 特色与改良 | 实测收益 |
| --- | --- | --- | --- |
| **声纹过滤** | 无 | **零延迟旁路声纹门控**：本地 `sherpa-onnx` CAM++（2 线程启动预热）+ 云端 HTTP 双向兜底；150 字朗读自动中位数校准（安全下限 `0.42`） | **0ms** 额外出字延迟，本人实测相似度 `0.58–0.75`，稳定过滤他人/背景音 |
| **说完即改口** | 需单独快捷键，AX 盲区易失败 | **单次 LLM 语义改口 + 终端安全退格替换**：复用录音键在同一次请求内判定 `dictate / revise / undo`，经 `ReviseOutputValidator` 护栏放行；终端（Rex / Terminal / iTerm2 / Warp / Ghostty）禁用 `Cmd+A`，改用最小公共前缀 `Backspace + Cmd+V` | 零二次 LLM 耗时，**0 终端全选事故**，历史记录原地红删蓝增 Diff |
| **ASR → LLM 提示词** | 单条 `user` 消息 ~3,100 字（~1,970 tokens），不识别 Rex / T3 Code / Cursor | **`system` / `user` 前缀缓存拆分 + 瘦身 55%+**：静态规则固定进 `system` 命中 Prefix Cache；补齐 Rex / T3 Code / Cursor / Windsurf / Claude / Warp 场景识别；强化句中口水/口吃清理与字母拼读还原（`look→loop`、`G O A L 杠→GOAL-`） | Prompt 压缩至 `<1,250` 字，TTFT 与 Token 消耗大幅下降，保留直接口吻不公文化 |
| **端到端性能** | 每条拼音片段重复 ICU 转换；Volc 200ms 发包；粘贴固定等 150ms | **整句拼音缓存 + 100ms 发包 + 极短口令直出 + 粘贴提速**：片段替换缓存 `Pinyin.Transcription`；Volc `fast` 改 `100ms` 分片；`好的/收到/OK` 等无改口目标时跳过 LLM 直出；压缩粘贴前后等待 | 片段耗时从 `35–50ms` 降至 **`<2ms`**，全链路再砍 `300–500ms` |
| **词库管理** | 非惰性 `WrappingHStack` 标签云，2,000+ 词悬停重排卡顿 | **60fps 虚拟化 `LazyVGrid` + 词库体检 + 遗忘曲线记忆**：固定槽位零回流；按「英文术语 / 中文 / 热词记忆 / 异常词」分桶筛选，一键清理带括号/标点噪音词；支持热词一键转拼音片段、多选批量删；热词记忆按 `0.5^(Δt/半衰期)` 自动演化 | 2,400+ 热词 60fps 丝滑滚动，一键洗掉词典噪音 |
| **UI 与视觉体验** | 左侧栏 + 右侧二级胶囊双层嵌套；玻璃叠层与透明空框混用 | **全新冰蓝晶透图标 + 单行 52pt 一体化顶栏**：10 个杂乱入口合并为「首页 / 听写 / 词库 / 历史 / 引擎」5 大模块 + 右上角 `⋯` 菜单；统一浅灰画布 + 纯白卡片；首页新增实时电平微表与轻声/声纹/改口一键开关 | 释放 ~150pt 垂直视口，全站统一 Apple 原生单层质感 |
| **波形与动效** | 2pt 稀疏柱（7.7Hz 采样），线性缩放进退场 | **1.5pt 超细高密有机波形 + `CASpringAnimation`**：60Hz 前端电平采集、~19Hz 非对称快起缓落、3 点空间平滑、行波谐振与边缘三次羽化；原生弹簧进场 + 0.22s 柔和退场；`pluck` 起音零渐入 + 120ms 速降音量 | 每一帧贴合 ProMotion 屏，提示音清脆、降音量无拖尾 |
| **效率与自愈能力** | 切模式靠记多组快捷键；休眠/故障虚拟麦需手动恢复 | **5 项创意功能 + 全链路自愈**：按 App 自动切模式、无输入框语音速记箱、动态变量语音宏（`{date}`/`{time}`/`{clipboard}`/`{uuid}`）、静音虚拟麦 600ms 自动切内置麦并支持一键永久拉黑、深夜轻声模式（2.4x `tanh` 软增益）；合盖/唤醒/切网自愈 + 22s 防卡死看门狗 | 合盖醒来秒用，虚拟麦不再坑人，永不卡死在「处理中」 |

---

## 全部核心改良详解

### 1. 零延迟旁路声纹过滤（Bypass Voiceprint）
- **边说边出字，零阻塞**：音频流 0ms 直通 ASR，完全不牺牲实时流式反馈；同时在旁路缓存有效语音，松手瞬间与 ASR `isFinal` 并行运行 1 次整段 CAM++ 向量比对。
- **150 字自动校准，免手调阈值**：朗读引导段落后自动切分重叠窗、剔除离群段，以样本两两相似度中位数自动定阈（下限 `0.42`），声纹档案与云端密钥仅存本机永不外泄。

### 2. 单次 LLM 语义改口与终端安全替换
- **自然口语即改口**：在 60 秒窗口内说完再按录音键纠正（如「改成 DEV 分支」「不是测试是测纸」「撤销」），无需额外分类器请求，直接在智能感知单次 LLM 调用里完成判断与改写。
- **终端绝对安全**：严格禁止对 Rex、Terminal、iTerm2、Warp、Ghostty 等终端发送 `Cmd+A`；自动计算最小公共前缀，只发必需的 `Backspace` + `Cmd+V` 局部替换后缀，并在历史页原地渲染**红删蓝增 Diff**。

### 3. 5 项为重度语音用户打造的生产力工具
- **按应用自动切模式**：只记一个 `Fn` 键，按当前前台 App（指定应用优先于场景分类）自动套用不同处理模式。
- **语音速记收件箱**：看网页或文档时没点进输入框也能直接说，内容自动收入首页「速记箱」卡片（空时自动隐藏），不再被下一次 `Cmd+C` 冲掉。
- **动态变量语音宏**：片段替换支持 `{date}`、`{time}`、`{datetime}`、`{weekday}`、`{clipboard}`、`{uuid}`，说一句触发词直接展开当前日期或剪贴板。
- **错麦一键拉黑 & 实时电平微表**：外接/虚拟麦无信号 600ms 内无缝切回内置麦并提示一键永久拉黑；首页麦克风胶囊内嵌 4 柱实时电平微表。
- **深夜轻声模式（Whisper Boost）**：菜单栏、首页与设置一键开启，前端启用 2.4x `tanh` 软削波增益并下调起音与声纹门限，深夜贴近麦克风轻声说话照样稳准。

### 4. 启动、睡眠唤醒与异常兜底
- **冷启动减负**：热词云同步、本地模型与 ONNX 声纹模型后台异步预热，主线程即刻响应热键；启动即并发预热音频、ASR 与 LLM 连接。
- **全自动生命周期自愈**：`SystemLifecycleResilience` 监听 `willSleep`、`didWake`、`screensDidWake` 与 `NWPathMonitor` 网络切换——休眠前恢复音量清废连接，唤醒后自动检查并恢复 `CGEventTap` 热键监听与音频拓扑；内置 22 秒 `ProcessingStallWatchdog` 兜底任何系统音频或半开连接异常。

---

## 快速安装与使用

### 直接下载安装包
前往 **[GitHub Releases](https://github.com/code-lixm/type4u/releases)** 下载最新版 `Type4U-v1.0.0-cloud.dmg`（Apple Silicon + Intel 通用，需 macOS 14+），拖入「应用程序」后授予**麦克风**与**辅助功能**权限即可使用。

> 首次打开若遇到 macOS 未公证提示，右键点击 App 选择「打开」，或在终端执行一次：
> ```bash
> xattr -cr /Applications/Type4U.app
> ```

### 从源码构建与本地安装
```bash
git clone https://github.com/code-lixm/type4u.git
cd type4u

# 单核低负载运行测试（不占满 CPU）
nice -n 10 swift test -j 1

# 编译并打包 Universal App（默认版本 1.0.0）
SWIFT_BUILD_JOBS=1 VARIANT=cloud ARCH=universal bash scripts/package-app.sh
```

---

## GitHub Actions 自动发布 Release

仓库已内置 **[`.github/workflows/release.yml`](.github/workflows/release.yml)**，从 `v1.0.0` 起支持两种零人工干预发布方式：

1. **打 Tag 自动发布（推荐）**：
   ```bash
   git tag v1.0.0
   git push origin v1.0.0
   ```
2. **网页一键触发**：打开 GitHub 仓库 → **Actions** → **Release Type4U** → **Run workflow**，输入版本号（如 `1.0.0`）即可。

工作流会在 `macos-15` 上自动完成：核心单测验证 → Universal Release 编译 → 生成 `Type4U-v<ver>-cloud.dmg`、`Type4U-v<ver>-cloud.zip` 与 `SHA256SUMS.txt` → 自动创建 GitHub Release 并附带更新说明。

> **可选 Apple Developer ID 签名与公证**：若在仓库 Secrets 中配置 `APPLE_CERTIFICATE_P12`、`APPLE_CERTIFICATE_PASSWORD`（以及可选的 `APPLE_NOTARY_APPLE_ID`、`APPLE_NOTARY_TEAM_ID`、`APPLE_NOTARY_PASSWORD`），工作流会自动签名并完成 Apple 公证；未配置时自动降级为 ad-hoc 签名并正常发布，开箱即用。

---

## 致谢与许可证

- **上游项目**：[joewongjc/type4me](https://github.com/joewongjc/type4me) — 衷心感谢原作者 [@joewongjc](https://github.com/joewongjc) 与社区贡献者奠定的优秀基础。
- **开源生态**：[sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) · [SenseVoice](https://github.com/FunAudioLLM/SenseVoice) · [Qwen3-ASR](https://github.com/QwenLM/Qwen3-ASR) · [mlx-qwen3-asr](https://github.com/moona3k/mlx-qwen3-asr)
- **许可证**：[MIT License](LICENSE)

<br />

---

<a id="english"></a>

<p align="center">
  <a href="#zh-cn">简体中文</a> · <b>English</b>
</p>

<p align="center">
  <img src="docs/images/type4me_icon.png" width="104" height="104" alt="Type4U App Icon" />
</p>

<h1 align="center">Type4U</h1>

<p align="center">
  <strong>Native macOS Voice Input Re-Engineered for Speed, Precision &amp; Silky 60Hz Craft</strong>
</p>

<p align="center">
  <a href="https://github.com/code-lixm/type4u/releases/latest"><img src="https://img.shields.io/github/v/release/code-lixm/type4u?label=release&color=0071EC&style=flat-square" alt="Latest release" /></a>
  <a href="https://github.com/code-lixm/type4u/actions/workflows/release.yml"><img src="https://img.shields.io/github/actions/workflow/status/code-lixm/type4u/release.yml?label=release%20CI&style=flat-square" alt="Release CI" /></a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20Universal-111827?style=flat-square" alt="macOS 14+ Universal" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-16A34A?style=flat-square" alt="MIT License" /></a>
</p>

<p align="center">
  <img src="docs/images/hero-showcase.jpg" width="100%" alt="Type4U Hero Showcase" />
</p>

**Type4U** is an open-source, privacy-first native macOS voice input app evolved from [joewongjc/type4me](https://github.com/joewongjc/type4me) (huge thanks to [@joewongjc](https://github.com/joewongjc) and all upstream contributors). Starting fresh at **`v1.0.0`**, Type4U re-engineers the end-to-end voice pipeline around **zero-latency bypass speaker verification**, **terminal-safe single-call semantic revision**, **prefix-cached LLM prompting**, **60Hz silky animations**, and a **clean single-layer native macOS UI**.

### What's New & Improved Over Type4Me

| Area | Upstream Type4Me | Type4U `v1.0.0` |
| --- | --- | --- |
| **Voiceprint Filtering** | Not available | **Zero-latency bypass CAM++ (`sherpa-onnx`) + cloud fallback**: audio streams straight to ASR with `0ms` added lag while a parallel full-utterance speaker check runs at stop; 150-char guided auto-calibration (median-based, `0.42` floor) |
| **Spoken Revision** | Dedicated shortcut; AX-blind apps fail | **Single-call inline semantic revision + terminal-safe Backspace patch**: reuse your dictation hotkey to revise or undo inside the same IntelliSense LLM call; never sends `Cmd+A` to terminals (Rex, Terminal, iTerm2, Warp, Ghostty), rendering in-place red/blue diffs in History |
| **Prompt & Token Efficiency** | ~3,100-char single `user` message (~1,970 tokens) | **Prefix-cached `system`/`user` split (-55% static size)**: invariant rules pinned in `system` for upstream Prefix Cache hits; added Rex, T3 Code, Cursor, Windsurf, Claude, Warp detection; stronger stutter cleanup & technical spelling restoration |
| **Pipeline Latency** | Per-rule ICU pinyin recomputation; 200ms audio chunks | **Cached sentence pinyin (`<2ms`)**, 100ms Volc streaming chunks, zero-LLM fast path for trivial acknowledgements, tighter clipboard paste timing |
| **Vocabulary & Memory** | Non-lazy `WrappingHStack` chip reflow lag | **60fps virtualized `LazyVGrid`**, category filters, 1-click noisy-entry cleanup, hotword-to-pinyin-snippet conversion, and forgetting-curve hotword memory (`0.5^(Δt/halfLife)`) |
| **macOS UI & Motion** | Multi-layer sidebar + nested sub-tabs; 7.7Hz 2pt bars | **5-module unified 52pt toolbar**, pure white cards on soft gray canvas, **1.5pt 60Hz silky waveform** with asymmetric attack/release & edge feathering, native `CASpringAnimation` panel transitions |
| **Power Features & Resilience** | Manual mode switching & sleep recovery | **Auto-Mode by App**, **Voice Scratchpad Inbox**, **Dynamic Snippet Macros** (`{date}`, `{time}`, `{clipboard}`, `{uuid}`), **Silent Virtual-Mic Auto-Fallback & Blacklist**, **Whisper Boost**, plus full Sleep/Wake/Network self-healing & 22s Stall Watchdog |

### Automated Releases (`v1.0.0+`)

Push a version tag (`git tag v1.0.0 && git push origin v1.0.0`) or trigger **Actions → Release Type4U → Run workflow** to automatically test, build the Universal macOS app, package `Type4U-v1.0.0-cloud.dmg` + `.zip` + `SHA256SUMS.txt`, and publish a GitHub Release. Optional Developer ID signing and Apple notarization activate automatically when Apple secrets are configured.

### License

[MIT License](LICENSE)
