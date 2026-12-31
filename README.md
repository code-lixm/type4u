<p align="center">
  <b>简体中文</b> · <a href="README.en.md">English</a>
</p>

<p align="center">
  <img src="docs/images/type4u-icon.png" width="112" height="112" alt="Type4U 图标" />
</p>

<h1 align="center">Type4U</h1>

<p align="center">
  <strong>按住说话，字落指尖——专为 macOS 打磨的极速语音输入与桌面操控中枢</strong>
</p>

<p align="center">
  <a href="https://github.com/code-lixm/type4u/releases/latest"><img src="https://img.shields.io/github/v/release/code-lixm/type4u?label=%E6%9C%80%E6%96%B0%E7%89%88%E6%9C%AC&color=0071EC&style=flat-square" alt="最新版本" /></a>
  <a href="https://github.com/code-lixm/type4u/actions/workflows/release.yml"><img src="https://img.shields.io/github/actions/workflow/status/code-lixm/type4u/release.yml?label=%E8%87%AA%E5%8A%A8%E5%8F%91%E5%B8%83&style=flat-square" alt="自动发布" /></a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20%E9%80%9A%E7%94%A8-0F172A?style=flat-square" alt="macOS 14+ 通用" />
  <img src="https://img.shields.io/badge/%E5%8E%9F%E7%94%9F%E6%9E%B6%E6%9E%84-Swift%20%E5%BE%AE%E5%86%85%E6%A0%B8-007AFF?style=flat-square" alt="Swift 原生微内核" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/%E5%BC%80%E6%BA%90%E5%8D%8F%E8%AE%AE-MIT-16A34A?style=flat-square" alt="MIT 开源协议" /></a>
</p>

<p align="center">
  <img src="docs/images/hero-zh.jpg" width="100%" alt="Type4U — 按住说话，字落指尖" />
</p>

市面上的语音输入法大多只做一件事：等你讲完，转圈几秒，再吐出一堆带口水词和错别字的文字。

**Type4U 想做的是完全不同的体验**：按住 `Fn`，3D 声波随声点亮，文字几乎与声音同步落下；刚说错一个词，不用伸手删，直接开口就能原地修正；不想翻层层菜单找按钮，直接让它在屏幕上高亮指路甚至代你操作——而这一切，都运行在一个仅约 **18 MB**、无 Electron、隐私 100% 留存本机的原生 Swift 应用里。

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

### 1. 丝滑到上瘾的 macOS 原生交互
- **MacBook 刘海灵动岛**：在带物理刘海的 MacBook 上，录音状态直接从顶部刘海自然延展，不遮挡底部输入框和终端；外接显示器自动切换为顶部居中灵动胶囊，并同时承载桌面操控的实时状态与急停按钮。
- **60Hz 立体 3D 交叉丝带音波**：告别生硬的跳动方块，采用双相交叉丝带与超细光柱渲染，声音自右向左随声量明暗流动，静音时沉静收敛，说话瞬间立体点亮；配合原生弹簧物理进退场，全程运行在渲染层不掉帧。
- **Apple 控制中心风格菜单栏**：把原先冗长的 17 项下拉列表重做为一目了然的控制中心弹窗——顶部状态与主动作、2×2 高频总开关磁贴（声纹过滤 / 说完改口 / 深夜轻声 / 灵动岛）、麦克风与引擎内联速切，一抬手就搞定。

### 2. 零延迟旁路声纹：只听你的声音，绝不拖慢出字
- **0ms 旁路架构**：说话时音频不经缓冲直接送往识别引擎，实时出字丝毫不慢；松手瞬间在后台并行完成声纹比对，彻底解决传统声纹“先截断再识别”带来的明显延迟。
- **跨会话自校准 + 防误伤分段隔离**：150 字朗读引导即可自动定阈，兼顾日常随口说话的自然波动与旁人防串音；遇到「自己说完、电视或旁人插话」的混合录音，自动剥离非本人片段并只保留你的原声转写。声纹向量 100% 存储在本地。

### 3. 说完直接用嘴改口，且对终端绝对安全
- **单次大模型语义改口**：说完 60 秒内发现识别错了，无需选中文字、无需切模式，再按一次录音键直接说「把麦改成 main」「去掉最后一句」「撤销」即可原地修正——直接复用智能感知的同一次大模型请求，不额外增加等待时间。
- **终端永不误全选**：针对 Rex、Terminal、iTerm2、Warp、Ghostty 等终端自动禁用 `Cmd+A`，精确计算最小公共前缀，仅用最少次数的退格与局部粘贴完成修补；历史记录里自动以**红删蓝增**清晰标注改动，并喂给**遗忘曲线热词记忆**，常用词越用越准。

### 4. 微内核插件底座 + 桌面看屏指路与操控
- **纯 Swift 微内核 + 跨语言外部插件**：新增独立协议内核 `Type4UPluginCore`，7 项内置能力全部以插件形态统一治理；同时开放基于标准输入输出管道（JSON-RPC 2.0）的外部进程插件宿主机，无论 Rust、Swift、Go 还是 Python 都能零耦合接入，崩溃隔离、权限白名单受内核强约束。
- **离线轻装本地识别（Telegram TinyASR 外置插件）**：不把几百 MB 模型硬塞进主程序——通过一键脚本将 Apache 2.0 协议的 `TinyASR` 编译为独立外部插件（中文模型仅 35.5 MB、内存约 120 MB、原生适配 Apple Silicon M1+），自动注入遗忘曲线 Top 32 活跃热词偏置。
- **看屏指路 & 受控桌面操控（Skydive 级内核原语）**：
  - **指路模式（零风险）**：不接管鼠标，分析当前窗口后直接在全屏鼠标穿透浮层上画高亮框与步骤提示，复杂软件一问就找到按钮。
  - **受控实操模式**：优先读取系统无障碍控件树（零坐标漂移、省 80% Token），遇到画布或 Electron 界面自动按需附带窗口截图走视觉大模型定位；执行中按 `Fn` 随时插话转向。
  - **安全底线写死在内核**：密码框与钥匙串永久拦截；涉及删除、付款、发送或终端回车时强制暂停等待确认；按 `Esc` 或晃动物理鼠标瞬间触发硬急停。

### 5. 为高频创作者与开发者打磨的效率细节
- **前缀缓存 Prompt 瘦身**：将智能感知静态规则压缩超 55% 并拆分进独立 `system` 角色命中上游前缀缓存，输入 Token 砍半；原生识别 Rex、T3 Code、Cursor、Windsurf、Claude、Warp 等现代开发工具，中英混说、字母拼读还原更准，保留你的直接口吻不改写成官话。
- **60fps 虚拟化词库 & 一键体检**：数千条热词流畅滚动不卡顿，自动检出带释义/标点/单字的脏词条一键清理，支持多选批量操作与一键转拼音片段替换。
- **5 项顺手小工具**：按当前前台应用自动切模式、无输入框自动落入「语音速记箱」、支持 `{date}` / `{time}` / `{clipboard}` / `{uuid}` 的动态语音宏、故障虚拟麦克风 600ms 自动切回内置麦并一键拉黑、深夜轻声增益模式。
- **睡眠唤醒与异常全自动自愈**：合盖休眠前恢复音量、清理待失效连接；开盖或切换 Wi-Fi / VPN 后自动复活热键监听、重连音频与网络预热，内置 22 秒防卡死看门狗，彻底告别“醒来按 `Fn` 没反应”。

---

## 相比上游 Type4Me，我们改良了什么？

| 体验维度 | 上游 Type4Me | Type4U `v1.0.0` 改良与亮点 | 带来的实际变化 |
| --- | --- | --- | --- |
| **整体架构** | 能力耦合在主流程，本地与云端分裂打包 | **纯 Swift 微内核 + 跨语言外部进程插件体系** | 主程序恒定 ~18 MB，重型引擎按需外置且崩溃隔离 |
| **桌面操控** | 仅支持 18 条预设系统动作 | **Skydive 级内核原语 + 穿透指路层 + AX/视觉双定位 + 语音插话** | 从“打字工具”进化为可看屏指路、可安全操控桌面的语音中枢 |
| **声纹过滤** | 无 | **0ms 旁路声纹 + 跨会话中位数校准 + 2.5s 防误伤分段隔离** | 不拖慢实时出字，同时精准挡住旁人/电视串音 |
| **语音改口** | 需记单独快捷键，终端/浏览器易失败 | **复用录音键单次 LLM 语义改口 + 终端最小退格局部修补** | 开口就能改错或撤销，终端绝不误触发全选 |
| **顶部交互与动效** | 传统平铺菜单 + 底部单条 7.7Hz 粗柱 | **控制中心弹窗 + MacBook 刘海灵动岛 + 60Hz 3D 交叉丝带音波** | 不遮挡输入框、暗明层次分明、60Hz 原生弹簧手感 |
| **提示词与响应速度** | 单条 `user` 约 1,970 Token；200ms 发包 | **`system` 前缀缓存拆分（减半）+ 100ms 发包 + 拼音缓存 `<2ms` + 短词直出** | 出字更快、更省 Token，深度适配 Rex / T3 Code / Cursor |
| **离线本地识别** | ~720 MB 打包 / 约 8 GB 内存占用 | **外部 `TinyASR` 插件（35.5 MB / ~120 MB 内存 / 支持 32 热词偏置）** | 零 Python 依赖，M1 及以上原生满速离线运行 |
| **词库与界面** | 多层侧边栏 + 非惰性标签悬停抖动 | **单行一体化顶栏 + 纯白卡片 + 60fps 虚拟化词库 + 脏词一键体检** | 数千条词库丝滑不抖，视觉清爽统一 |
| **效率与可靠性** | 手动切模式，休眠/虚拟麦异常需手动处理 | **自动切模式 / 速记箱 / 动态宏 / 错麦拉黑 / 轻声模式 / 唤醒自愈** | 开盖即用、虚拟麦不再坑人、绝不卡死在“处理中” |

---

## 快速开始

### 1. 下载安装（推荐）
前往 **[GitHub Releases](https://github.com/code-lixm/type4u/releases)** 下载通用安装包 `Type4U-v1.0.0-cloud.dmg`（支持 Apple Silicon 与 Intel，需 macOS 14 及以上），拖入「应用程序」并按提示授予**麦克风**与**辅助功能**权限即可使用。

> 首次打开若遇到 macOS 未公证拦截，右键 App 选择「打开」，或在终端运行一次：
> ```bash
> xattr -cr /Applications/Type4U.app
> ```

### 2. 可选：一键安装离线 `TinyASR` 外部插件（35.5 MB）
想体验零 Python、极低内存占用的离线中文识别，在仓库根目录执行一次即可自动编译并挂载到插件中心（不污染主程序）：
```bash
CARGO_BUILD_JOBS=1 bash scripts/build-tinyasr-plugin.sh
```

### 3. 从源码单核低负载构建与测试
```bash
git clone https://github.com/code-lixm/type4u.git
cd type4u

# 单核低优先级运行测试（不占满 CPU）
nice -n 10 swift test -j 1

# 单核打包 Universal 版本（默认 1.0.0）
nice -n 10 env SWIFT_BUILD_JOBS=1 APP_VERSION=1.0.0 VARIANT=cloud ARCH=universal bash scripts/package-app.sh
```

### 4. GitHub Actions 自动发布 Release
已配置 **[`.github/workflows/release.yml`](.github/workflows/release.yml)**，从 `v1.0.0` 起推送标签或网页手动触发即可全自动测试、打包通用 `DMG` / `ZIP` / `SHA256SUMS.txt` 并发布 Release：
```bash
git tag v1.0.0 && git push origin v1.0.0
```
> 若在仓库 Secrets 配置 Apple Developer ID 证书与公证凭据，工作流将自动完成签名与 Apple 公证；未配置时自动以 ad-hoc 签名正常发布。

---

## 致谢与开源协议

- **致谢上游**：[joewongjc/type4me](https://github.com/joewongjc/type4me) — 感谢原作者 [@joewongjc](https://github.com/joewongjc) 与所有上游贡献者。
- **生态组件**：[Telegram TinyASR](https://github.com/dkaraush/tinyasr) · [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) · [SenseVoice](https://github.com/FunAudioLLM/SenseVoice) · [Qwen3-ASR](https://github.com/QwenLM/Qwen3-ASR)
- **许可证**：[MIT License](LICENSE)
