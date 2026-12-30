#!/bin/bash
set -euo pipefail

# Builds and installs Telegram TinyASR (`dkaraush/tinyasr`, Apache-2.0) as a
# standalone out-of-process stdio JSON-RPC 2.0 plugin for Type4U.
# Keeps Type4U's main app bundle clean (~18 MB) with zero bundled ASR models.

PLUGIN_ID="org.telegram.tinyasr"
PLUGIN_DIR="${TYPE4U_PLUGIN_DIR:-$HOME/Library/Application Support/Type4Me/plugins/$PLUGIN_ID}"
BUILD_ROOT="${TMPDIR:-/tmp}/type4u-tinyasr-build"
JOBS="${CARGO_BUILD_JOBS:-1}"

echo "==> Installing Telegram TinyASR external plugin into:"
echo "    $PLUGIN_DIR"

mkdir -p "$PLUGIN_DIR/models" "$BUILD_ROOT"

if [ ! -d "$BUILD_ROOT/tinyasr/.git" ]; then
    echo "==> Cloning dkaraush/tinyasr..."
    git clone --depth 1 https://github.com/dkaraush/tinyasr.git "$BUILD_ROOT/tinyasr"
fi

echo "==> Generating tinyasr-plugin Rust wrapper crate..."
WRAPPER_DIR="$BUILD_ROOT/tinyasr-plugin"
mkdir -p "$WRAPPER_DIR/src"

cat >"$WRAPPER_DIR/Cargo.toml" <<EOF
[package]
name = "tinyasr-plugin"
version = "1.0.0"
edition = "2024"

[dependencies]
tinyasr = { path = "../tinyasr" }
base64 = "0.22"
serde = { version = "1", features = ["derive"] }
serde_json = "1"

[profile.release]
opt-level = 3
lto = "thin"
codegen-units = 1
EOF

cat >"$WRAPPER_DIR/src/main.rs" <<'RUST'
use base64::Engine as _;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::env;
use std::fs;
use std::io::{self, BufRead, Write};
use std::path::PathBuf;

#[derive(Deserialize)]
struct RpcRequest {
    id: Option<String>,
    method: String,
    params: Option<Value>,
}

#[derive(Serialize)]
struct RpcResponse {
    jsonrpc: &'static str,
    id: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    result: Option<Value>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<Value>,
}

fn send_resp(
    stdout: &mut io::BufWriter<io::StdoutLock<'_>>,
    id: String,
    result: Option<Value>,
    error: Option<Value>,
) {
    let resp = RpcResponse { jsonrpc: "2.0", id, result, error };
    if let Ok(line) = serde_json::to_string(&resp) {
        let _ = writeln!(stdout, "{line}");
        let _ = stdout.flush();
    }
}

fn pcm16_le_to_f32(bytes: &[u8]) -> Vec<f32> {
    let mut out = Vec::with_capacity(bytes.len() / 2);
    for chunk in bytes.chunks_exact(2) {
        let sample = i16::from_le_bytes([chunk[0], chunk[1]]);
        out.push(sample as f32 / 32768.0);
    }
    out
}

fn join_words(words: &[tinyasr::Word]) -> String {
    let mut s = String::new();
    for w in words {
        if !s.is_empty() && !w.join {
            s.push(' ');
        }
        s.push_str(&w.text);
    }
    s
}

struct ActiveRun<'m> {
    session: tinyasr::Session<'m>,
    committed: Vec<tinyasr::Word>,
    partial: Vec<tinyasr::Word>,
}

impl<'m> ActiveRun<'m> {
    fn apply_events(&mut self, events: Vec<tinyasr::Event>) {
        for ev in events {
            match ev {
                tinyasr::Event::Commit(words) => {
                    self.committed.extend(words);
                    self.partial.clear();
                }
                tinyasr::Event::Replace(words) => {
                    self.committed = words;
                    self.partial.clear();
                }
                tinyasr::Event::Partial { open, tail } => {
                    self.partial = open;
                    self.partial.extend(tail);
                }
                tinyasr::Event::Eou { .. } => {}
            }
        }
    }

    fn current_texts(&self) -> (String, String) {
        (join_words(&self.committed), join_words(&self.partial))
    }
}

fn main() {
    let args: Vec<String> = env::args().collect();
    let plugin_dir = env::current_dir().unwrap_or_else(|_| PathBuf::from("."));
    let model_path = args.get(1).map(PathBuf::from).unwrap_or_else(|| plugin_dir.join("models/zh.tzf"));
    let vad_path = args.get(2).map(PathBuf::from).unwrap_or_else(|| plugin_dir.join("models/silero_vad.onnx"));

    let asr_bytes = fs::read(&model_path).unwrap_or_else(|e| {
        eprintln!("Failed to read ASR model {}: {e}", model_path.display());
        std::process::exit(2);
    });
    let vad_bytes = fs::read(&vad_path).unwrap_or_else(|e| {
        eprintln!("Failed to read Silero VAD {}: {e}", vad_path.display());
        std::process::exit(2);
    });

    let mut models = tinyasr::Models::load(tinyasr::Files {
        asr: &asr_bytes,
        vad: &vad_bytes,
    })
    .unwrap_or_else(|e| {
        eprintln!("Failed to load TinyASR models: {e}");
        std::process::exit(3);
    });
    // Use 2 threads for snappy Apple Silicon CPU inference without saturating the machine.
    models.set_threads(2);

    let stdin = io::stdin();
    let stdout_raw = io::stdout();
    let mut stdout = io::BufWriter::new(stdout_raw.lock());
    let mut active: Option<ActiveRun<'_>> = None;

    for line_res in stdin.lock().lines() {
        let Ok(line) = line_res else { break };
        let trimmed = line.trim();
        if trimmed.is_empty() { continue; }
        let req: RpcRequest = match serde_json::from_str(trimmed) {
            Ok(r) => r,
            Err(_) => continue,
        };
        let Some(id) = req.id else { continue };

        match req.method.as_str() {
            "ping" | "asr.health" => {
                let langs: Vec<&str> = models.langs();
                send_resp(&mut stdout, id, Some(json!({ "ok": true, "langs": langs, "chunk_ms": models.chunk_ms() })), None);
            }
            "asr.start" => {
                let lang = req.params.as_ref()
                    .and_then(|p| p.get("language"))
                    .and_then(|v| v.as_str())
                    .unwrap_or("zh-Hans");
                let resolved_lang = match lang {
                    "zh" | "zh-CN" | "zh_CN" => "zh-Hans",
                    "zh-TW" | "zh-HK" | "zh_TW" => "zh-Hant",
                    other => other,
                };
                let hotwords: Vec<String> = req.params.as_ref()
                    .and_then(|p| p.get("hotwords"))
                    .and_then(|v| v.as_array())
                    .map(|arr| arr.iter().filter_map(|x| x.as_str().map(String::from)).collect())
                    .unwrap_or_default();

                match tinyasr::Session::new(&models, resolved_lang, tinyasr::Options::default()) {
                    Ok(mut session) => {
                        if !hotwords.is_empty() {
                            let refs: Vec<&str> = hotwords.iter().take(32).map(|s| s.as_str()).collect();
                            session.set_context_phrases(&refs, 1.5);
                        }
                        active = Some(ActiveRun {
                            session,
                            committed: Vec::new(),
                            partial: Vec::new(),
                        });
                        send_resp(&mut stdout, id, Some(json!({ "ready": true, "language": lang, "hotword_count": hotwords.len().min(32) })), None);
                    }
                    Err(e) => {
                        send_resp(&mut stdout, id, None, Some(json!({ "code": -32010, "message": format!("{e}") })));
                    }
                }
            }
            "asr.audio" => {
                let b64 = req.params.as_ref()
                    .and_then(|p| p.get("pcm16_base64"))
                    .and_then(|v| v.as_str())
                    .unwrap_or("");
                if let Some(run) = active.as_mut() {
                    if let Ok(raw) = base64::engine::general_purpose::STANDARD.decode(b64) {
                        let samples = pcm16_le_to_f32(&raw);
                        if !samples.is_empty() {
                            let events = run.session.push(&samples);
                            run.apply_events(events);
                        }
                    }
                    let (confirmed, partial) = run.current_texts();
                    send_resp(&mut stdout, id, Some(json!({
                        "confirmed": confirmed,
                        "partial": partial,
                        "is_final": false
                    })), None);
                } else {
                    send_resp(&mut stdout, id, None, Some(json!({ "code": -32011, "message": "No active ASR session" })));
                }
            }
            "asr.finish" => {
                if let Some(mut run) = active.take() {
                    let events = run.session.finish();
                    run.apply_events(events);
                    let (confirmed, partial) = run.current_texts();
                    let full = if partial.is_empty() {
                        confirmed
                    } else if confirmed.is_empty() {
                        partial
                    } else {
                        format!("{confirmed}{partial}")
                    };
                    send_resp(&mut stdout, id, Some(json!({
                        "confirmed": full,
                        "partial": "",
                        "is_final": true
                    })), None);
                } else {
                    send_resp(&mut stdout, id, Some(json!({ "confirmed": "", "partial": "", "is_final": true })), None);
                }
            }
            "asr.cancel" => {
                active = None;
                send_resp(&mut stdout, id, Some(json!({ "cancelled": true })), None);
            }
            _ => {
                send_resp(&mut stdout, id, None, Some(json!({ "code": -32601, "message": "Method not found" })));
            }
        }
    }
}
RUST

echo "==> Compiling tinyasr-plugin (single-core, low priority: CARGO_BUILD_JOBS=$JOBS)..."
nice -n 10 env CARGO_BUILD_JOBS="$JOBS" cargo build --release --manifest-path "$WRAPPER_DIR/Cargo.toml"
cp "$WRAPPER_DIR/target/release/tinyasr-plugin" "$PLUGIN_DIR/tinyasr-plugin"
chmod +x "$PLUGIN_DIR/tinyasr-plugin"

echo "==> Installing quantized Chinese TinyASR model (35.5 MB) & Silero VAD (1.8 MB)..."
HF_BASE="${HF_ENDPOINT:-https://hf-mirror.com}/TelegramMessenger/TinyASR/resolve/main/models"
if [ ! -f "$PLUGIN_DIR/models/zh.tzf" ]; then
    if [ -f "$BUILD_ROOT/tinyasr/models/zh.tzf.gz" ]; then
        cp "$BUILD_ROOT/tinyasr/models/zh.tzf.gz" "$PLUGIN_DIR/models/zh.tzf.gz"
    else
        curl -fSL "$HF_BASE/zh.tzf.gz" -o "$PLUGIN_DIR/models/zh.tzf.gz"
    fi
    gunzip -f "$PLUGIN_DIR/models/zh.tzf.gz"
fi
if [ ! -f "$PLUGIN_DIR/models/silero_vad.onnx" ]; then
    if [ -f "$BUILD_ROOT/tinyasr/models/silero_vad.onnx.gz" ]; then
        cp "$BUILD_ROOT/tinyasr/models/silero_vad.onnx.gz" "$PLUGIN_DIR/models/silero_vad.onnx.gz"
    else
        curl -fSL "$HF_BASE/silero_vad.onnx.gz" -o "$PLUGIN_DIR/models/silero_vad.onnx.gz"
    fi
    gunzip -f "$PLUGIN_DIR/models/silero_vad.onnx.gz"
fi

cat >"$PLUGIN_DIR/manifest.json" <<EOF
{
  "apiVersion": 1,
  "id": "org.telegram.tinyasr",
  "name": "TinyASR Local Engine",
  "localizedNameZH": "Telegram TinyASR 本地极速识别",
  "version": "1.0.0",
  "summary": "35 MB Apache-2.0 quantized Zipformer running natively on Apple Silicon NEON with 32-phrase hotword biasing.",
  "localizedSummaryZH": "35 MB 极轻量离线语音识别，原生 Apple Silicon NEON（支持 M1）与 Top 32 热词偏置，零 Python 依赖。",
  "author": "Telegram / dkaraush",
  "iconSymbol": "waveform.circle.fill",
  "slots": ["asr"],
  "permissions": ["audio.read", "store.rw"],
  "runtime": {
    "type": "stdio",
    "executable": "tinyasr-plugin",
    "args": ["models/zh.tzf", "models/silero_vad.onnx"]
  },
  "homepageURL": "https://github.com/dkaraush/tinyasr"
}
EOF

echo "==> Smoke testing tinyasr-plugin ping..."
printf '{"jsonrpc":"2.0","id":"1","method":"ping"}\n' | (cd "$PLUGIN_DIR" && ./tinyasr-plugin models/zh.tzf models/silero_vad.onnx)
echo "==> TinyASR plugin installed successfully at $PLUGIN_DIR"
