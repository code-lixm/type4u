# Type4Me 邮件语音插件（mail）开发设计

> 分支：`feat/c9adbfe8`
> 文档类型：开发设计
> 文档状态：当前有效
> 设计日期：2026-12-31
> 插件 ID：`com.type4u.mail`（外部 stdio 插件，`agent` 槽位）

## 1. 设计摘要

新增独立邮件插件，让用户通过语音完成「起草 → 确认 → 发送」与「查信 / 搜信 / 读信」。
插件是纯 Type4U 外部插件（Python 标准库实现 IMAP/SMTP），**运行时不依赖 Orca 或
mcp-email-server**；Orca Email bot 的 5 个邮箱账号（qiye/qq/mail163/gmail/icloud）
由维护者用一次性脚本迁移到 Type4Me 自己的存储（**不是产品功能**，产品只提供手动添加邮箱入口）：

- 账号元数据：`Application Support/Type4Me/mail-accounts.json`（0600，`MailAccountsStore`）
- 密码/授权码：登录钥匙串 `com.type4me.scalar`，键 `tf_mail_<name>_imap|smtp`（`KeychainService`）
- 凭据只在插件进程启动时经环境变量 `TYPE4ME_MAIL_ACCOUNTS_JSON` 传入（与 Freefall 桥接同一模式），不落插件文件。

## 2. 组成

| 文件 | 职责 |
|---|---|
| `plugins/com.type4u.mail/manifest.json` | 插件清单：slots=["agent"]，permissions=["store.rw","llm.proxy"]，stdio 入口 plugin.py |
| `plugins/com.type4u.mail/plugin.py` | NDJSON JSON-RPC 服务：mail.draft/send/cancel/list/search/read/accounts/contacts.* |
| `plugins/com.type4u.mail/selftest.py` | 离线自测（mock IMAP/SMTP，覆盖全部方法与错误路径） |
| `scripts/install-mail-plugin.sh` | 复制插件目录到 `Application Support/Type4Me/plugins/` |
| `Sources/Type4Me/Services/MailAccountsStore.swift` | 账号存储 + 插件 env JSON 合成 |
| `Sources/Type4Me/Services/MailContactsFile.swift` | 设置页直接读写插件 `store/contacts.json`（插件每次调用重读该文件） |
| `Sources/Type4Me/Plugins/MailBridge.swift` | `PluginHost.invokeExternal` 封装；待发送草稿状态；最近列表缓存（供「读第 N 封」）；`{mail_draft}` 提示词摘要 |
| `Sources/Type4Me/Actions/Implementations/MailActions.swift` | 8 个语音 action：mail_draft/send/cancel/set_address/list/search/read/accounts |
| `Sources/Type4Me/UI/Settings/MailSettingsSection.swift` | 设置 → 插件 → 邮件：导入/账号管理/草稿确认卡/通讯录 |
| `Tests/Type4MeTests/MailPluginTests.swift` | Swift 侧测试（存储、导入 fixture、通讯录、action 注册、提示词注入、JSON 桥接） |

## 3. 语音链路（Mac 操作模式）

1. 用户：「给汤佳瑾发邮件，说明天下午三点开会」
   → LLM 输出 `mail_draft`（to 可用联系人名字或地址）→ 插件解析联系人、生成草稿
   → 浮条提示「草稿就绪（qiye）：致 …。说『发』发送，『取消』放弃」。
2. 用户：「发」→ `mail_send` → SMTP 发送（可选 APPEND 已发送副本）→「已发送 ✓」。
   「取消」→ `mail_cancel`。
3. 查信：「看下今天的邮件」→ `mail_list(since=today)`；「读第二封」→ `mail_read(index=2)`
   （index 对应最近一次 list/search 结果，缓存在 MailBridge）。
4. 缺地址：草稿 unresolved 非空时拒绝发送；用户说「地址是 …」→ `mail_set_address`
   记住联系人并用原始输入重新解析草稿。

安全规则（与 Orca Email bot 一致）：**绝不跳过起草直接发送**；草稿 30 分钟过期；
设置页草稿卡提供「发送 / 取消草稿」按钮作为语音之外的确认路径。
`{mail_draft}` 变量注入 Mac 操作提示词（`PromptContext` 两条展开路径），
让 LLM 知道当前是否有待确认草稿。内置模式刷新逻辑（ModeStorage）始终采用最新
canonical 提示词，模板更新对已有安装自动生效。

## 4. 插件契约要点

- 错误码：-32601 未知方法 / -32602 参数无效 / -32010 外部失败；
  固定短语 `no accounts configured`、`no pending draft`、`unresolved recipients` 由宿主映射本地化文案。
- 超时与降级：socket 20s，失败重试一次；qiye 读信失败自动降级 mail163，
  note=`qiye unavailable, fell back to mail163`（宿主本地化）。继承已知问题：
  icloud IMAP 本机不通（发信 SMTP 587 STARTTLS 可用）、gmail/qiye 间歇 60s 超时。
- 网易系 IMAP 登录后发 ID 命令（避免 Unsafe Login）。
- `store/contacts.json`、`store/pending_draft.json` 每次调用从磁盘重读；
  宿主可直写 contacts.json（设置页/导入），插件只在 contacts.* 方法写它。
- 中文主题/发件人用 decode_header + charset 回退；正文优先 text/plain。

## 5. 账号配置（产品行为）与一次性迁移（维护者动作）

- **产品行为**：设置 → 插件 → 邮件 →「添加邮箱」手动配置（名称/地址/IMAP/SMTP/授权码，
  内置 QQ/163/企业邮/Gmail/iCloud 服务器预设快速填充）。没有任何「从 Orca/其它产品导入」入口。
- **一次性迁移**（仅本机，已由维护者脚本执行，不随产品分发）：只读解析 Orca
  `~/.config/mcp-email-server/managed.sqlite3` 的账号/端点，按 `secret_binding` 从钥匙串
  服务 `mcp-email-server-managed` 取授权码，写入 `mail-accounts.json` 与 Type4Me 钥匙串
  （`com.type4me.scalar`，信任应用设为 Type4Me）；并从历史邮件元数据提取「名字→邮箱」
  种子写入插件 `store/contacts.json`。迁移后与 Orca 完全解耦。

## 6. 同步与本机边界

邮箱账号与凭据**本机不同步**（v1 有意为之）：密码在各自 Mac 的登录钥匙串，
只同步元数据会在另一台 Mac 上产生无凭据的死账号；每台 Mac 各自导入或添加。
`mail-accounts.json` 不加入 `SyncController.sources()`，也不新增任何 `tf_`
UserDefaults 偏好（SyncedPreferences 覆盖测试不受影响）。通讯录同理随插件目录本机保存。

## 7. 验证

- `python3 plugins/com.type4u.mail/selftest.py`（离线协议自测）
- `swift build`
- `swift test --filter MailPluginTests`（另跑 PluginArchitectureTests 防回归）
- 真机语音体验交给用户：导入 → 起草 → 确认发送 → 查信读信（编号复测步骤随交付给出）。