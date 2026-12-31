# Type4U Plugin SDK 开发指南

> Language: **简体中文** | [English](PLUGIN_SDK.en.md)

Type4U 采用**微内核 + 零耦合外部进程插件**架构：主程序保持约 18 MB 轻量，所有重型本地推理引擎（如 TinyASR、blood-stt、Whisper）与第三方生态桥接（如 MCP、自定义工作流）均可在独立进程中运行，通过标准输入输出（`stdio`）交换 **NDJSON（每行一条 JSON-RPC 2.0 消息）**。

支持任何能够读写 `stdin`/`stdout` 的语言：**Rust、Swift、Python、Go、Node.js、C/C++、Blood** 等。

---

## 1. 目录结构与安装路径

一个合法的外部插件就是一个普通文件夹，最少包含 2 个文件：

```text
com.example.my-plugin/
├── manifest.json        # 插件清单（协议版本、槽位、最小权限、启动方式）
├── my-plugin            # 可执行入口（需具备 chmod +x 权限）
└── models/              # 可选：模型权重、词表或其他只读资源
```

- **系统安装目录**：`~/Library/Application Support/Type4Me/plugins/<plugin-id>/`
- **导入方式**：打开 Type4U **设置 → 插件中心 → 外部插件**，点击 **「导入本地插件目录…」**，选中包含 `manifest.json` 的文件夹即可自动校验并导入。

---

## 2. `manifest.json` 清单规范

所有字段均对应 `Type4UPluginCore.PluginManifest`（当前协议版本 `apiVersion: 1`）：

```json
{
  "apiVersion": 1,
  "id": "com.example.my-asr",
  "name": "My Local ASR",
  "localizedNameZH": "我的本地语音识别",
  "version": "1.0.0",
  "summary": "Lightweight offline speech recognition plugin over stdio JSON-RPC 2.0.",
  "localizedSummaryZH": "基于 stdio JSON-RPC 2.0 的轻量离线语音识别插件。",
  "author": "Your Name",
  "iconSymbol": "waveform.circle.fill",
  "slots": ["asr"],
  "permissions": ["audio.read", "store.rw"],
  "runtime": {
    "type": "stdio",
    "executable": "my-plugin",
    "args": ["--lang", "zh-Hans"]
  },
  "homepageURL": "https://github.com/your-org/my-asr-plugin"
}
```

### 2.1 扩展槽位（`slots`）

| 槽位值 | 用途 | 典型场景 |
| --- | --- | --- |
| `asr` | 语音转文字引擎 | TinyASR、blood-stt、Whisper、企业内网私有 ASR |
| `audio_gate` | 旁路声学过滤 | 声纹识别（CAM++）、VAD / 降噪门控 |
| `pipeline` | 文本前后处理钩子 | 专业术语替换、隐私脱敏、合规审查 |
| `destination` | 识别结果输出目标 | 写入 Obsidian / Notion / 自定义 Webhook |
| `agent` | 交互式桌面或工具代理 | Skydive 桌面操控、MCP Server 桥接、自动化助手 |

### 2.2 最小权限模型（`permissions`）

插件**必须**在 `manifest.json` 中显式声明所调用的内核能力；未声明或插件被禁用时，Type4U 内核一律返回错误 `-32001`（`Unauthorized`）：

| 权限值 | 说明 | 高危标识 |
| --- | --- | --- |
| `audio.read` | 读取 16 kHz 单声道 PCM16 语音流 | 否 |
| `voice.events` | 接收语音打断 / 中途转向 / 确认事件 | 否 |
| `ax.read` | 读取当前前台窗口的 Accessibility 控件树 | 否 |
| `overlay.draw` | 在屏幕上绘制穿透式高亮框与状态横幅 | 否 |
| `llm.proxy` | 复用 Type4U 已配置的大模型进行补全（无需插件自管 API Key） | 否 |
| `store.rw` | 读写插件自有目录及本地配置 | 否 |
| `screen.capture` | 截取当前前台窗口图像（Base64 JPEG） | **是** |
| `input.actuate` | 执行鼠标点击、滚轮、键入与快捷键（受内核安全策略与确认门禁保护） | **是** |

> **内核硬安全护栏**：无论插件声明何种权限，密码框（`AXSecureTextField`）、钥匙串与系统安全弹窗均由内核永久拦截；`Esc` 键或用户移动鼠标立即触发全局急停（`-32003`）。

### 2.3 运行时配置（`runtime`）

```json
{
  "type": "stdio",
  "executable": "my-plugin",
  "args": ["--model", "models/zh.bin"]
}
```

- `executable` 为相对路径时，自动相对于插件目录解析；也支持绝对路径（如 `/usr/bin/python3`）。
- 进程工作目录（`cwd`）自动设为插件目录。
- 所有调试日志请写往 **`stderr`**，严禁向 `stdout` 输出非 JSON-RPC 内容。

---

## 3. `stdio` JSON-RPC 2.0（NDJSON）通信协议

每条消息为**单行紧凑 JSON + 换行符 `\n`**，支持双向请求：

- **Host → Plugin**：Type4U 调度插件能力（如健康检查、流式 ASR 识别）。
- **Plugin → Host**：插件向 Type4U 内核发起反向能力调用（如读取 AX 树、截屏、画屏指引、调用大模型）。

### 3.1 Host → Plugin 标准方法（以 `asr` 槽位为例）

#### 1) 健康检查：`ping` / `asr.health`

请求：
```json
{"jsonrpc":"2.0","id":"req-1","method":"ping"}
```

响应：
```json
{"jsonrpc":"2.0","id":"req-1","result":{"ok":true,"langs":["zh-Hans","en"],"chunk_ms":320}}
```

#### 2) 开始会话：`asr.start`

请求：
```json
{"jsonrpc":"2.0","id":"req-2","method":"asr.start","params":{"language":"zh-Hans","hotwords":["Type4U","Skydive","EventKit"]}}
```

响应：
```json
{"jsonrpc":"2.0","id":"req-2","result":{"ready":true,"language":"zh-Hans","hotword_count":3}}
```

#### 3) 推送音频分片：`asr.audio`

音频格式固定为 **16 kHz、单声道、16-bit signed little-endian PCM**，经标准 Base64 编码：

请求：
```json
{"jsonrpc":"2.0","id":"req-3","method":"asr.audio","params":{"pcm16_base64":"AAAA..."}}
```

响应：
```json
{"jsonrpc":"2.0","id":"req-3","result":{"confirmed":"明天下午","partial":"三点开会","is_final":false}}
```

#### 4) 结束会话：`asr.finish`

请求：
```json
{"jsonrpc":"2.0","id":"req-4","method":"asr.finish"}
```

响应：
```json
{"jsonrpc":"2.0","id":"req-4","result":{"text":"明天下午三点开会","is_final":true}}
```

---

### 3.2 Plugin → Host 反向内核原语（`host.*`）

外部插件可将 JSON-RPC Request 写到 `stdout` 调用内核能力，随后从 `stdin` 读取匹配 `id` 的 Response：

| 方法名 | 所需权限 | 参数示例 | 返回结果 |
| --- | --- | --- | --- |
| `host.ax.snapshot` | `ax.read` | 无 | 前台窗口压缩 AX 控件树文本（`e1..e64`）或 `null` |
| `host.screen.capture` | `screen.capture` | 无 | `{"base64JPEG":"...","pixelWidth":1280,"pixelHeight":800}` |
| `host.overlay.show` | `overlay.draw` | `{"x":120,"y":80,"width":240,"height":36,"label":"搜索框","banner":"正在定位"}` | `true` |
| `host.overlay.clear` | `overlay.draw` | 无 | `true` |
| `host.input.actuate` | `input.actuate` | `{"kind":"click","elementRef":"e5","targetLabel":"发送"}` | `"allowed"` 或内核安全拦截错误 |
| `host.llm.complete` | `llm.proxy` | `{"system":"...","user":"..."}` | 模型输出纯文本字符串 |

### 3.3 标准错误码

| 错误码 | 含义 |
| --- | --- |
| `-32601` | 方法不存在（Method not found） |
| `-32602` | 参数格式无效（Invalid params） |
| `-32001` | 缺少对应权限或插件未启用（Unauthorized） |
| `-32002` | 被内核安全护栏拦截或需用户确认（Safety blocked / requires confirmation） |
| `-32003` | 全局急停生效（Emergency stop active） |
| `-32010` | 外部能力执行失败（如屏幕录制未授权 / 模型加载失败） |
| `-32020` | `host.llm.complete` 上游模型请求失败 |

---

## 4. 5 分钟极简 Python 插件示例

创建目录 `demo-asr-plugin/` 并放入以下两个文件：

### `manifest.json`

```json
{
  "apiVersion": 1,
  "id": "com.example.demo-asr",
  "name": "Demo Echo ASR",
  "localizedNameZH": "示例语音插件（Python）",
  "version": "1.0.0",
  "summary": "Minimal Python stdio JSON-RPC 2.0 plugin template.",
  "localizedSummaryZH": "最小可运行 Python stdio JSON-RPC 2.0 插件模板。",
  "author": "Developer",
  "iconSymbol": "terminal",
  "slots": ["asr"],
  "permissions": ["audio.read"],
  "runtime": {
    "type": "stdio",
    "executable": "plugin.py",
    "args": []
  }
}
```

### `plugin.py`（记得执行 `chmod +x plugin.py`）

```python
#!/usr/bin/env python3
import base64
import json
import sys

audio_bytes = 0

def reply(req_id, result=None, error=None):
    msg = {"jsonrpc": "2.0", "id": req_id}
    if error is not None:
        msg["error"] = error
    else:
        msg["result"] = result
    sys.stdout.write(json.dumps(msg, ensure_ascii=False) + "\n")
    sys.stdout.flush()

for raw_line in sys.stdin:
    line = raw_line.strip()
    if not line:
        continue
    req = json.loads(line)
    req_id = req.get("id")
    if req_id is None:
        continue
    method = req.get("method")
    params = req.get("params") or {}

    if method in ("ping", "asr.health"):
        reply(req_id, {"ok": True, "langs": ["zh-Hans", "en"]})
    elif method == "asr.start":
        audio_bytes = 0
        reply(req_id, {"ready": True, "language": params.get("language", "zh-Hans")})
    elif method == "asr.audio":
        chunk = base64.b64decode(params.get("pcm16_base64", ""))
        audio_bytes += len(chunk)
        reply(req_id, {"confirmed": "", "partial": f"已接收 {audio_bytes} 字节音频", "is_final": False})
    elif method == "asr.finish":
        reply(req_id, {"text": f"测试完成，共处理 {audio_bytes} 字节 PCM16", "is_final": True})
    else:
        reply(req_id, error={"code": -32601, "message": f"Unknown method: {method}"})
```

### 本地自测

```bash
chmod +x demo-asr-plugin/plugin.py
printf '%s\n' \
  '{"jsonrpc":"2.0","id":"1","method":"ping"}' \
  '{"jsonrpc":"2.0","id":"2","method":"asr.start","params":{"language":"zh-Hans"}}' \
  '{"jsonrpc":"2.0","id":"3","method":"asr.finish"}' \
  | ./demo-asr-plugin/plugin.py
```

测试通过后，在 Type4U **设置 → 插件中心 → 外部插件 → 导入本地插件目录…** 选中 `demo-asr-plugin/` 即可完成安装。

---

## 5. 生产级参考实现

- **Telegram TinyASR 本地识别插件（Rust + Apple Silicon NEON + Top 32 热词偏置）**：见仓库内 [scripts/build-tinyasr-plugin.sh](../scripts/build-tinyasr-plugin.sh)。
- **微内核协议源码**：见 [Sources/Type4UPluginCore/](../Sources/Type4UPluginCore/)（`PluginManifest.swift`、`PluginJSONRPC.swift`、`PluginHostCapabilities.swift`、`PluginSafetyPolicy.swift`）。
