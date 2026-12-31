<p align="center">
  <a href="README.md">English</a> · <b>简体中文</b> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a>
</p>

<p align="center">
  <img src="docs/images/type4u-icon.png" width="112" height="112" alt="Type4U 图标" />
</p>

<h1 align="center">Type4U</h1>

<p align="center">
  <strong>按住说话，字落指尖——专为 macOS 打磨的极速语音输入、习惯画像与桌面操控中枢</strong>
</p>

<p align="center">
  <a href="https://github.com/code-lixm/type4u/releases/latest"><img src="https://img.shields.io/github/v/release/code-lixm/type4u?label=%E6%9C%80%E6%96%B0%E7%89%88%E6%9C%AC&color=0071EC&style=flat-square" alt="最新版本" /></a>
  <a href="https://github.com/code-lixm/type4u/actions/workflows/release.yml"><img src="https://img.shields.io/github/actions/workflow/status/code-lixm/type4u/release.yml?label=%E8%87%AA%E5%8A%A8%E5%8F%91%E5%B8%83&style=flat-square" alt="自动发布" /></a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20%E9%80%9A%E7%94%A8-0F172A?style=flat-square" alt="macOS 14+ 通用" />
  <img src="https://img.shields.io/badge/%E5%A4%9A%E5%9B%BD%E8%AF%AD%E8%A8%80-18%20%E5%9B%BD%E8%87%AA%E5%8A%A8%E9%80%82%E9%85%8D-007AFF?style=flat-square" alt="18 国语言自动适配" />
  <img src="https://img.shields.io/badge/%E5%8E%9F%E7%94%9F%E6%9E%B6%E6%9E%84-Swift%20%E5%BE%AE%E5%86%85%E6%A0%B8-007AFF?style=flat-square" alt="Swift 原生微内核" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/%E5%BC%80%E6%BA%90%E5%8D%8F%E8%AE%AE-MIT-16A34A?style=flat-square" alt="MIT 开源协议" /></a>
</p>

<p align="center">
  <img src="docs/images/hero-zh.jpg" width="100%" alt="Type4U — 按住说话，字落指尖" />
</p>

市面上的语音输入法大多只做一件事：等你讲完，转圈几秒，再吐出一堆带口水词和错别字的文字。

**Type4U 想做的是完全不同的体验**：按住 `Fn`，60Hz 3D 立体声波随声点亮，文字几乎与声音同步落下；刚说错一个词，不用伸手删，直接开口就能原地修正；插上公司机械键盘，系统自动感知硬件并切回办公习惯；需要记日程或操控软件，直接语音写入原生 Apple 日历/提醒事项或在屏幕高亮指路——而这一切，都运行在一个仅约 **18 MB**、无 Electron、隐私 100% 留存本机的原生 Swift 应用里。

> Type4U 自 **`v1.0.0`** 起独立演进，最初基于开源项目 [joewongjc/type4me](https://github.com/joewongjc/type4me) 深度重构与扩展（衷心感谢原作者 [@joewongjc](https://github.com/joewongjc) 与社区贡献者的奠基工作）。

---

## 一眼看懂完整体验

<p align="center">
  <img src="docs/images/workflow-zh.svg" width="100%" alt="Type4U 语音听写、原地改口与桌面操控流程" />
</p>

<p align="center">
  <img src="docs/images/bento-zh.jpg" width="100%" alt="Type4U 四大核心体验：刘海灵动岛与 3D 音波、零延迟旁路声纹过滤、说完直接用嘴改口、看屏指路与桌面操控" />
</p>

---

## 现在就能用上的核心特性

### 1. 原生 macOS 交互与双屏差异化灵动岛
- **真物理刘海 vs 外接扩展屏双态灵动岛**：自动识别 MacBook 物理刘海（纯黑 `#000000` 贴顶双翼 + 零底雾对称脉冲细丝波）与外接无刘海显示器（悬浮曜石玻璃胶囊 + macOS WindowServer 原生无毛边阴影 + 全宽 60Hz 3D 莫比乌斯双丝带光波）。
- **Apple 控制中心风格菜单栏**：采用 `.ultraThinMaterial` 半透明毛玻璃弹窗——顶部状态与「开始听写」、2×2 高频总开关磁贴、麦克风 / 识别引擎 / 大模型 / 场景预设内联速切与快捷入口。
- **智能感知深夜轻声增益**：默认 `智能感知（Auto）`，自动追踪环境底噪，仅对低音量轻声或夜间耳语（`22:00–07:00`）平滑补增益，正常说话秒回 `1.0×` 零干预，风扇底噪绝不放大。

### 2. 18 国主流语言与时区全链路自动适配
- **自动感知系统语言与时区（匹配不到默认英文）**：原生兼容 18 个主流国家与语种（英 / 简中 / 繁中 / 日 / 韩 / 西 / 法 / 德 / 葡 / 意 / 俄 / 阿 / 印 / 泰 / 越 / 印尼 / 土 / 荷），自动适配内置前缀缓存提示词、改口提示词、MBTI 画像指令、Skydive 桌面规划回复语言、声纹校准朗读段与 Apple Speech / TinyASR 默认语种，并在设置页实时提示当前识别引擎的语种兼容性。

### 3. MBTI 输入性格画像 & 物理键盘感知多 Mac 场景预设
- **MBTI 输入性格与动态 Prompt 画像**：结合口述表达特征、活跃时段、零权限情境环境与切配置习惯，持续演化你的 4 维表达画像（`E/I` · `N/S` · `T/F` · `J/P`），动态融入 `user` 侧提示词（完全不破坏上游 Prefix Cache），越用越懂你的口吻。
- **多 Mac 场景预设（预设库同步、本机激活独立）**：内置「公司工位」「家里书房」「移动便携」并支持自定义，预设库随 Sync 同步到所有 Mac，但每台电脑独立保留自己的激活场景互不覆盖。
- **零权限物理键盘自动感知**：通过 IOKit HID 自动识别外接机械/蓝牙键盘与 MacBook 内建键盘，插拔即无感切回对应场景习惯，并支持 `Fn + Tab` 一键循环切换。

### 4. 遗忘曲线热词自动晋升（自动/手工清晰区分 + 二次替换）
- **免打扰自动晋升**：高频纠错词达到阈值或经模型提炼后自动晋升生效，不再弹窗等你逐个确认。
- **明确区分「自动」与「手工」并支持二次替换**：词库与记忆卡片上清晰展示蓝色「自动」标签与「手工」标签；发现系统自动晋升的词不理想，随时原地点击二次替换或删除，修改后自动转为「手工」并留存原词记录。

### 5. 零延迟旁路声纹、终端安全改口与原生 EventKit 日程待办
- **0ms 旁路声纹过滤**：说话时音频 0 阻塞直通识别，松手瞬间并行完成 CAM++ 跨会话声纹校验与 2.5s 防误伤分段隔离，精准拦下旁人/电视串音且不吞本人长短句。
- **单次 LLM 语义改口**：说完 60 秒内再按 `Fn` 说「把麦改成 main」「撤销」，同一次请求即可原地修补；终端（Rex / Terminal / iTerm2 / Warp / Ghostty）走最小公共前缀退格 + 局部粘贴，绝不误发 `Cmd+A`。
- **原生 Apple 日历与提醒事项（`Fn + T`）**：内置「待办日程」模式，自动区分带时间块的会议/约会写入 Apple 日历、任务写入 Apple 提醒事项，支持一句话拆多条与查询今日/本周安排，原生走 EventKit 自动同步 iCloud。

### 6. 微内核插件底座、Plugin SDK 与 Skydive 桌面操控
- **9 大内置插件 + 跨语言外部进程宿主机（`stdio` JSON-RPC 2.0）**：支持 Rust / Swift / Python / Go / Blood 任意语言编写外部插件，提供完整 **[Plugin SDK 开发指南](docs/PLUGIN_SDK.md)**（[English](docs/PLUGIN_SDK.en.md)）。
- **可选外置 `TinyASR` 本地离线插件（35.5 MB）**：零 Python、约 120 MB 内存、Apple Silicon NEON 加速 + Top 32 热词偏置，主程序始终保持 ~18 MB 轻量。
- **Skydive 看屏指路与受控桌面操控**：AX 控件树优先 + 按需视觉截图定位、全屏穿透高亮指路、执行中按 `Fn` 语音插话转向、密码框永久拦截与 `Esc`/移鼠硬急停。

---

## 顺手 `Fn` 快捷键一览

| 模式 | 主快捷键 | 备选切换 | 核心用途 |
| --- | --- | --- | --- |
| **智能感知** | 长按 `Fn` | `⌥1` | 日常主力听写 + 原地语义改口 |
| **随便问** | `Fn + Space` | `⌥2` | 选中文本提问或随时口述问答 |
| **Mac 操作** | 按住 `Fn + M` | `⌥3` | 打开微信/各类中英应用、系统设置、桌面指路 |
| **待办日程** | 按住 `Fn + T` | `⌥4` | 自动写入 Apple 日历 / 提醒事项或查今日日程 |
| **翻译模式** | 按住 `Fn + Shift` | `⌥5` | 18 国语言双向实时互译 |
| **场景预设切换** | `Fn + Tab` | 物理键盘自动切 | 循环切换公司/家里/便携场景习惯 |
| **润色 / Prompt / 直接交付 / 快速** | `Fn + W` / `P` / `D` / `Q` | — | 单手首字母助记，支持设置页一键重置 |

---

## 相比上游 Type4Me，我们改良了什么？

| 体验维度 | 上游 Type4Me | Type4U `v1.0.0` 改良与亮点 | 带来的实际变化 |
| --- | --- | --- | --- |
| **整体架构** | 能力耦合在主流程，本地与云端分裂打包 | **纯 Swift 微内核 + 跨语言外部进程插件 + 完整 Plugin SDK** | 主程序恒定 ~18 MB，重型引擎按需外置且崩溃隔离 |
| **全球多语种** | 仅中英且默认硬编码中文 | **18 国语言/时区自动感知 + 英文兜底 + 识别引擎兼容提示** | 全球用户开箱即用，提示词/校准/模型全方位适配 |
| **个性与多端同步** | 多 Mac 静态覆盖同一套配置 | **MBTI 动态 Prompt 画像 + IOKit 物理键盘感知多 Mac 场景预设** | 公司/家里独立保留习惯，Prompt 越用越贴合本人 |
| **热词记忆** | 每次晋升需手工逐条确认 | **达阈自动晋升 + 自动/手工明确区分 + 支持原地二次替换** | 零打扰自动生效，发现不准随时一键纠正 |
| **桌面与日程** | 仅 18 条预设系统动作 | **Skydive AX/VLM 指路操控 + 原生 EventKit 日历/提醒 + 中文应用名启动** | 直接管日程待办、看屏指路与安全操控桌面 |
| **声纹过滤** | 无 | **0ms 旁路声纹 + 跨会话校准 + 2.5s 防误伤分段隔离** | 不拖慢实时出字，挡住旁人串音且不误切本人 |
| **语音改口** | 需记单独快捷键，终端易失败 | **复用 `Fn` 单次 LLM 语义改口 + 终端最小退格局部修补** | 开口就能改错或撤销，终端绝不误触发全选 |
| **交互与动效** | 传统平铺菜单 + 底部 7.7Hz 粗柱 | **双屏差异化灵动岛 + WindowServer 原生阴影 + 控制中心弹窗 + 60Hz 3D 音波** | 不遮挡输入框、边缘零毛边、原生弹簧手感 |
| **提示词与速度** | 单条 `user` 约 1,970 Token | **前缀缓存 `system`/`user` 拆分（减半）+ 100ms 发包 + 拼音缓存 `<2ms`** | 出字更快、Token 砍半，深度适配 Rex / T3 Code / Cursor |
| **可靠性** | 休眠/虚拟麦需手动恢复 | **智能轻声感知 + 虚拟麦拉黑 + 睡眠唤醒自愈 + 22s 看门狗** | 开盖即用、绝不卡死在「处理中」 |

---

## 快速开始

### 1. 下载安装（推荐）
前往 **[GitHub Releases](https://github.com/code-lixm/type4u/releases)** 下载通用安装包 `Type4U-v1.0.0-cloud.dmg`（Apple Silicon + Intel 通用，需 macOS 14+），拖入「应用程序」并授予**麦克风**与**辅助功能**权限即可使用。

> 首次打开若遇未公证提示，右键 App 选择「打开」，或在终端运行一次：
> ```bash
> xattr -cr /Applications/Type4U.app
> ```

### 2. 可选：一键安装离线 `TinyASR` 外部插件（35.5 MB）
```bash
CARGO_BUILD_JOBS=1 bash scripts/build-tinyasr-plugin.sh
```

### 3. 从源码单核低负载构建与测试
```bash
git clone https://github.com/code-lixm/type4u.git
cd type4u
nice -n 10 swift test -j 1
nice -n 10 env SWIFT_BUILD_JOBS=1 APP_VERSION=1.0.0 VARIANT=cloud ARCH=universal bash scripts/package-app.sh
```

---

## 致谢与开源协议

- **致谢上游**：[joewongjc/type4me](https://github.com/joewongjc/type4me) — 感谢原作者 [@joewongjc](https://github.com/joewongjc) 与所有上游贡献者。
- **生态组件**：[Telegram TinyASR](https://github.com/dkaraush/tinyasr) · [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) · [SenseVoice](https://github.com/FunAudioLLM/SenseVoice) · [Qwen3-ASR](https://github.com/QwenLM/Qwen3-ASR)
- **许可证**：[MIT License](LICENSE)
