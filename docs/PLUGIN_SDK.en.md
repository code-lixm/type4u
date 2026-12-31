# Type4U Plugin SDK Guide

> Language: [简体中文](PLUGIN_SDK.md) | **English**

Type4U uses a **microkernel + out-of-process plugin** architecture. The core app stays lightweight (~18 MB), while heavy local inference engines (TinyASR, blood-stt, Whisper) and third-party bridges (MCP, custom workflows) run in isolated child processes communicating over `stdio` via **NDJSON (one JSON-RPC 2.0 object per line)**.

Any language that can read `stdin` and write `stdout` works out of the box: **Rust, Swift, Python, Go, Node.js, C/C++, Blood**, etc.

---

## 1. Directory Layout & Installation

An external plugin is a plain folder containing at least two files:

```text
com.example.my-plugin/
├── manifest.json        # Declarative plugin descriptor (API version, slots, permissions, runtime)
├── my-plugin            # Executable entry point (must have chmod +x)
└── models/              # Optional model weights, vocabularies, or assets
```

- **Install location**: `~/Library/Application Support/Type4Me/plugins/<plugin-id>/`
- **Import flow**: Open Type4U **Settings → Plugins → External**, click **"Install Folder…"**, and choose the directory containing `manifest.json`.

---

## 2. `manifest.json` Schema

All fields map directly to `Type4UPluginCore.PluginManifest` (`apiVersion: 1`):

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
    "args": ["--lang", "en"]
  },
  "homepageURL": "https://github.com/your-org/my-asr-plugin"
}
```

### 2.1 Extension Slots (`slots`)

| Slot | Purpose | Typical Use Cases |
| --- | --- | --- |
| `asr` | Speech-to-text engine | TinyASR, blood-stt, Whisper, private on-prem ASR |
| `audio_gate` | Bypass acoustic filter | Voiceprint verification (CAM++), VAD / denoiser |
| `pipeline` | Text pre/post-processing hook | Domain jargon rewrite, PII redaction, compliance |
| `destination` | Output sink | Obsidian, Notion, custom webhooks |
| `agent` | Interactive desktop / tool agent | Skydive desktop control, MCP server bridge |

### 2.2 Least-Privilege Permissions (`permissions`)

Every host capability a plugin calls must be declared in `manifest.json`. Undeclared capabilities or disabled plugins are rejected by the kernel with error `-32001` (`Unauthorized`):

| Permission | Description | High-Impact |
| --- | --- | --- |
| `audio.read` | Receive 16 kHz mono PCM16 audio frames | No |
| `voice.events` | Receive live voice steering / abort / confirm events | No |
| `ax.read` | Inspect frontmost window Accessibility element tree | No |
| `overlay.draw` | Draw click-through screen highlight rectangles & banners | No |
| `llm.proxy` | Call Type4U's configured LLM without managing API keys | No |
| `store.rw` | Read/write plugin-local storage & settings | No |
| `screen.capture` | Capture frontmost window image (Base64 JPEG) | **Yes** |
| `input.actuate` | Perform guarded mouse/keyboard actions (subject to kernel policy) | **Yes** |

> **Kernel Safety Guardrails**: Password fields (`AXSecureTextField`), Keychain, and system security dialogs are unconditionally blocked regardless of declared permissions. Pressing `Esc` or moving the mouse triggers an immediate global emergency stop (`-32003`).

### 2.3 Runtime (`runtime`)

```json
{
  "type": "stdio",
  "executable": "my-plugin",
  "args": ["--model", "models/en.bin"]
}
```

- Relative `executable` paths resolve against the plugin directory; absolute paths (e.g., `/usr/bin/python3`) are also supported.
- The child process `cwd` is set to the plugin directory.
- Write all diagnostic logs to **`stderr`** — never emit non-JSON-RPC bytes to `stdout`.

---

## 3. `stdio` JSON-RPC 2.0 (NDJSON) Protocol

Every message is a **single compact JSON object terminated by `\n`**. Communication is bidirectional:

- **Host → Plugin**: Type4U invokes plugin entry points (health checks, streaming ASR).
- **Plugin → Host**: The plugin calls permission-checked Host Kernel primitives (`host.*`).

### 3.1 Host → Plugin Methods (`asr` Slot)

#### 1) Health Check: `ping` / `asr.health`

Request:
```json
{"jsonrpc":"2.0","id":"req-1","method":"ping"}
```

Response:
```json
{"jsonrpc":"2.0","id":"req-1","result":{"ok":true,"langs":["en","zh-Hans"],"chunk_ms":320}}
```

#### 2) Start Session: `asr.start`

Request:
```json
{"jsonrpc":"2.0","id":"req-2","method":"asr.start","params":{"language":"en","hotwords":["Type4U","Skydive","EventKit"]}}
```

Response:
```json
{"jsonrpc":"2.0","id":"req-2","result":{"ready":true,"language":"en","hotword_count":3}}
```

#### 3) Push Audio Chunk: `asr.audio`

Audio format is fixed at **16 kHz, mono, 16-bit signed little-endian PCM**, Base64-encoded:

Request:
```json
{"jsonrpc":"2.0","id":"req-3","method":"asr.audio","params":{"pcm16_base64":"AAAA..."}}
```

Response:
```json
{"jsonrpc":"2.0","id":"req-3","result":{"confirmed":"Meet tomorrow","partial":"at 3 PM","is_final":false}}
```

#### 4) Finish Session: `asr.finish`

Request:
```json
{"jsonrpc":"2.0","id":"req-4","method":"asr.finish"}
```

Response:
```json
{"jsonrpc":"2.0","id":"req-4","result":{"text":"Meet tomorrow at 3 PM","is_final":true}}
```

---

### 3.2 Plugin → Host Kernel Primitives (`host.*`)

Plugins can write JSON-RPC Requests to `stdout` and await the matching Response on `stdin`:

| Method | Required Permission | Example Params | Result |
| --- | --- | --- | --- |
| `host.ax.snapshot` | `ax.read` | none | Compact frontmost AX tree summary (`e1..e64`) or `null` |
| `host.screen.capture` | `screen.capture` | none | `{"base64JPEG":"...","pixelWidth":1280,"pixelHeight":800}` |
| `host.overlay.show` | `overlay.draw` | `{"x":120,"y":80,"width":240,"height":36,"label":"Search","banner":"Guiding"}` | `true` |
| `host.overlay.clear` | `overlay.draw` | none | `true` |
| `host.input.actuate` | `input.actuate` | `{"kind":"click","elementRef":"e5","targetLabel":"Send"}` | `"allowed"` or kernel safety error |
| `host.llm.complete` | `llm.proxy` | `{"system":"...","user":"..."}` | Model text response string |

### 3.3 Error Codes

| Code | Meaning |
| --- | --- |
| `-32601` | Method not found |
| `-32602` | Invalid params |
| `-32001` | Missing plugin permission or plugin disabled |
| `-32002` | Blocked by kernel safety policy or awaiting confirmation |
| `-32003` | Global emergency stop active |
| `-32010` | Capability execution failed (e.g., missing Screen Recording permission) |
| `-32020` | Upstream `host.llm.complete` failure |

---

## 4. 5-Minute Minimal Python Plugin

Create `demo-asr-plugin/` with two files:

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

### `plugin.py` (run `chmod +x plugin.py`)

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
        reply(req_id, {"ok": True, "langs": ["en", "zh-Hans"]})
    elif method == "asr.start":
        audio_bytes = 0
        reply(req_id, {"ready": True, "language": params.get("language", "en")})
    elif method == "asr.audio":
        chunk = base64.b64decode(params.get("pcm16_base64", ""))
        audio_bytes += len(chunk)
        reply(req_id, {"confirmed": "", "partial": f"Received {audio_bytes} PCM bytes", "is_final": False})
    elif method == "asr.finish":
        reply(req_id, {"text": f"Processed {audio_bytes} bytes of PCM16 audio", "is_final": True})
    else:
        reply(req_id, error={"code": -32601, "message": f"Unknown method: {method}"})
```

### Local Smoke Test

```bash
chmod +x demo-asr-plugin/plugin.py
printf '%s\n' \
  '{"jsonrpc":"2.0","id":"1","method":"ping"}' \
  '{"jsonrpc":"2.0","id":"2","method":"asr.start","params":{"language":"en"}}' \
  '{"jsonrpc":"2.0","id":"3","method":"asr.finish"}' \
  | ./demo-asr-plugin/plugin.py
```

Then import `demo-asr-plugin/` via **Settings → Plugins → External → Install Folder…**.

---

## 5. Production Reference Implementation

- **Telegram TinyASR Local Plugin (Rust + Apple Silicon NEON + Top-32 hotword biasing)**: [scripts/build-tinyasr-plugin.sh](../scripts/build-tinyasr-plugin.sh)
- **Microkernel Core Protocol**: [Sources/Type4UPluginCore/](../Sources/Type4UPluginCore/) (`PluginManifest.swift`, `PluginJSONRPC.swift`, `PluginHostCapabilities.swift`, `PluginSafetyPolicy.swift`)
