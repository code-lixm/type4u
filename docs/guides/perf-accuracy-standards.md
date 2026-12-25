# 性能、内存与识别准确率验收标准

> 文档类型：验收标准
> 文档状态：当前有效
> 首次发布：2026-12-25
> 关联规范：`docs/guides/design-spec.md`

本文件定义每次改动性能、内存、准确率相关代码时必须满足的可测标准和日志字段。
标准以「实测值 + 日志可追溯」为准，不凭体感判断。

## 一、性能

| 指标 | 验收标准 | 验证方式 |
| --- | --- | --- |
| 智能感知 prompt 长度 | 固定模板 ≤ 2300 字符（基线 2529）；搜索框上下文 ≤ 80+40 字符、聊天 ≤ 120+60、其余 ≤ 300+100；50 字口述总 prompt ≤ 1800 tokens | 单测断言 + `debug.log` 的 `intelli sense prompt` 日志 |
| 智能感知首 token | 不高于改动前实测值（基线 391 ms，qwen-flash） | `debug.log` 的 `llm: first content token` |
| 按键到 `firstSample` | 不高于改动前实测值（前缀键基线 0.3–0.6 s，含 150 ms 前缀等待） | `debug.log` 的 `audio start timing` |
| 悬浮条出现 | 点击后 ≤ 0.1 s 开始可见（淡入 0.08 s） | `FloatingBarPlacementTests` |
| 历史库读写 | 无 `database is locked`；写历史不阻塞 UI 读 | `PRAGMA journal_mode=wal` + 日志 |

## 二、内存

| 指标 | 验收标准 | 验证方式 |
| --- | --- | --- |
| 空闲 RSS | ≤ 100 MB（基线约 65 MB） | `ps -o rss` |
| ASR 连接前音频缓冲 | 封顶 10 s（16 kHz/16-bit = 320 KB），超出丢最旧并记日志 | 单测 + `audio chunk buffer capped` 日志 |
| 整段录音缓冲 | 最长 120 s（约 3.8 MB）封顶，不额外复制 | 代码审查 + `maxHoldDuration` |
| 历史库 | 默认不自动删除用户历史；仅开启 WAL/mmap 控制内存 | 代码审查 |

## 三、识别准确率

| 指标 | 验收标准 | 验证方式 |
| --- | --- | --- |
| 热词权重 | 拉丁字母/数字词 `|10`；4 字及以上中文专有词 `|6`；其余保持服务端默认（4） | `VolcTableWeightTests` + 生成文件抽查 |
| 预录起始音保留 | 静音裁剪保留首个有声帧前 80 ms；噪声底自适应后不被裁掉起音 | `AudioPreRollTests` |
| 智能感知纠错 | 仅读音吻合且语境支持时改词；空 `vocabularyHints` 不改变 prompt | `IntelliSenseVocabularyHintPromptTests` |
| 上下文窗口 | 搜索框 ≤ 80 字符、聊天 ≤ 120 字符、开发/文档/邮件 ≤ 300 字符，尾部保留 | 单测 + prompt 日志 |

## 四、必须新增的日志

所有日志走 `DebugFileLogger.log`，格式固定为 `key=value` 便于 grep：

- `intelli sense prompt chars=<n> before=<n> after=<n> hints=<n> category=<s> control=<s>`
- `audio chunk buffer capped bytes=<n> dropped=<n>`
- `history store journal=wal busy_timeout=3000`
- 预录已有 `pre-roll capture started/cancelled/reused pre-roll bytes=<n>`
- 热词上传已有 `Created/Updated boosting table ... with <n> words`
