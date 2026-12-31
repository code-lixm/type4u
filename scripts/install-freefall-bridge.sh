#!/bin/bash
set -euo pipefail

# Installs or updates the optional `com.type4u.plugin.freefall-bridge` external plugin
# into Type4U's plugins folder using an isolated Python virtual environment (.venv).
# Skips Freefall's Swift UI, whisper.cpp, and microphone extras — voice & safety stay in Type4U.

PLUGIN_ID="com.type4u.plugin.freefall-bridge"
PLUGIN_DIR="${TYPE4U_PLUGIN_DIR:-$HOME/Library/Application Support/Type4Me/plugins/$PLUGIN_ID}"
UPSTREAM_GIT="https://github.com/walidboulanouar/freefall.git"

echo "==> Installing Freefall Brain Bridge external plugin into:"
echo "    $PLUGIN_DIR"

mkdir -p "$PLUGIN_DIR"

cat >"$PLUGIN_DIR/manifest.json" <<'JSON'
{
  "apiVersion": 1,
  "id": "com.type4u.plugin.freefall-bridge",
  "name": "Freefall Brain Bridge",
  "localizedNameZH": "Freefall Brain 桌面大脑桥接",
  "version": "1.0.0",
  "summary": "Out-of-process stdio bridge connecting Type4U's voice & kernel safety guardrails to upstream walidboulanouar/freefall Brain over Protocol v1.",
  "localizedSummaryZH": "外部 stdio 协议桥接插件：将 Type4U 语音输入与安全护栏连接到上游 Freefall Brain（支持自动复用 127.0.0.1:8765 或按需隔离拉起）。",
  "author": "Type4U / Freefall Ecosystem",
  "iconSymbol": "brain.filled.head.profile",
  "slots": ["agent"],
  "permissions": ["voice.events", "ax.read", "screen.capture", "overlay.draw", "input.actuate", "llm.proxy", "store.rw"],
  "runtime": {
    "type": "stdio",
    "executable": "freefall-bridge",
    "args": []
  },
  "homepageURL": "https://github.com/walidboulanouar/freefall"
}
JSON

cat >"$PLUGIN_DIR/freefall-bridge" <<'PY'
#!/usr/bin/env python3
"""Type4U <-> Freefall Brain stdio JSON-RPC 2.0 adapter (Freefall Protocol v1)."""
import asyncio, json, os, socket, subprocess, sys, time, uuid
from pathlib import Path

PLUGIN_DIR = Path(__file__).resolve().parent
VENV_PYTHON = PLUGIN_DIR / ".venv" / "bin" / "python"
VENV_FREEFALL = PLUGIN_DIR / ".venv" / "bin" / "freefall"
if VENV_PYTHON.exists() and Path(sys.executable).resolve() != VENV_PYTHON.resolve():
    os.execv(str(VENV_PYTHON), [str(VENV_PYTHON), __file__, *sys.argv[1:]])

import websockets  # noqa: E402
_brain_proc = None
_pending_host_calls = {}

def write_rpc(obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
    sys.stdout.flush()

def reply(req_id, result=None, error=None):
    msg = {"jsonrpc": "2.0", "id": req_id}
    if error is not None:
        msg["error"] = error
    else:
        msg["result"] = result
    write_rpc(msg)

def port_open(host, port):
    try:
        with socket.create_connection((host, port), timeout=0.25):
            return True
    except OSError:
        return False

def find_free_port():
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]

def ensure_brain_url(preferred_url):
    global _brain_proc
    if preferred_url.startswith("ws://127.0.0.1:"):
        try:
            port_str = preferred_url.split(":", 2)[2].split("/", 1)[0]
            if port_open("127.0.0.1", int(port_str)):
                return preferred_url
        except Exception:
            pass
    if _brain_proc is not None and _brain_proc.poll() is None:
        return os.environ.get("_TYPE4U_SPAWNED_BRAIN_URL", preferred_url)
    if not VENV_FREEFALL.exists():
        raise RuntimeError("Isolated .venv/bin/freefall not installed")
    port = find_free_port()
    provider = os.environ.get("FREEFALL_PROVIDER", "openai-compatible:default")
    _brain_proc = subprocess.Popen(
        [str(VENV_FREEFALL), "serve", "--host", "127.0.0.1", "--port", str(port), "--provider", provider],
        cwd=str(PLUGIN_DIR), stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, env=os.environ.copy(),
    )
    url = f"ws://127.0.0.1:{port}/v1/session"
    os.environ["_TYPE4U_SPAWNED_BRAIN_URL"] = url
    deadline = time.time() + 12.0
    while time.time() < deadline:
        if _brain_proc.poll() is not None:
            err = (_brain_proc.stderr.read() or b"").decode("utf-8", "replace")[-300:]
            raise RuntimeError(f"freefall serve exited early: {err}")
        if port_open("127.0.0.1", port):
            return url
        time.sleep(0.15)
    raise RuntimeError("Timed out waiting for isolated freefall-brain WebSocket")

async def call_host(method, params=None):
    req_id = str(uuid.uuid4())
    fut = asyncio.get_running_loop().create_future()
    _pending_host_calls[req_id] = fut
    write_rpc({"jsonrpc": "2.0", "id": req_id, "method": method, "params": params})
    return await asyncio.wait_for(fut, timeout=12.0)

async def run_agent(goal, mode, preferred_url):
    brain_url = ensure_brain_url(preferred_url)
    ax_snap = await call_host("host.ax.snapshot", {"format": "json"})
    summary = "Freefall Brain task completed"
    async with websockets.connect(brain_url, open_timeout=8) as ws:
        async def send_ff(msg_type, session_id, data):
            env = {"type": msg_type, "id": str(uuid.uuid4()), "ts": time.time(), "data": data}
            if session_id is not None:
                env["session"] = session_id
            await ws.send(json.dumps(env, ensure_ascii=False))
        app_name = (ax_snap or {}).get("appName") if isinstance(ax_snap, dict) else None
        wf = (ax_snap or {}).get("windowFrame") if isinstance(ax_snap, dict) else None
        w, h = int((wf or {}).get("width", 1440)), int((wf or {}).get("height", 900))
        await send_ff("session.create", None, {
            "client": "type4u-freefall-bridge", "platform": "macos", "mode": mode,
            "modes": ["dry-run", "background", "drive", "guide"], "drive_consent": mode == "drive",
            "confirmations": True, "target_app": app_name,
            "displays": [{"id": "main", "width_pt": w, "height_pt": h, "scale": 2.0, "origin": [0, 0]}], "capabilities": ["ink", "ax"],
        })
        session_id, deadline = None, time.time() + 35.0
        while time.time() < deadline:
            env = json.loads(await asyncio.wait_for(ws.recv(), timeout=max(1.0, deadline - time.time())))
            mtype, data = env.get("type"), env.get("data") or {}
            if mtype == "session.created":
                session_id = data.get("session") or env.get("session")
                if isinstance(ax_snap, dict):
                    elems = [{"n": i, "role": e.get("role", ""), "title": e.get("title", ""), "enabled": bool(e.get("isEnabled", True)), "x": int(e.get("x", 0)), "y": int(e.get("y", 0)), "w": int(e.get("width", 0)), "h": int(e.get("height", 0))} for i, e in enumerate(ax_snap.get("elements") or [], 1)]
                    await send_ff("ax.elements", session_id, {"table": ax_snap.get("summary", ""), "frame_seq": 1, "frame": {"w": w, "h": h}, "app": app_name or "", "elements": elems})
                await send_ff("input.text.append", session_id, {"text": goal, "spoken": True})
            elif mtype == "say" and data.get("text"):
                summary = data["text"]
                await call_host("host.overlay.show", {"banner": summary, "mode": "act" if mode == "drive" else mode})
            elif mtype == "ink.draw":
                shape, params = data.get("shape"), data.get("params") or {}
                if shape == "clear":
                    await call_host("host.overlay.clear")
                elif shape == "circle":
                    await call_host("host.overlay.show", {"kind": "circle", "x": params.get("x", 0), "y": params.get("y", 0), "radius": params.get("r", 24), "label": params.get("label") or summary, "banner": summary})
                elif shape == "arrow":
                    await call_host("host.overlay.show", {"kind": "arrow", "x": params.get("x1", 0), "y": params.get("y1", 0), "toX": params.get("x2", 0), "toY": params.get("y2", 0), "label": params.get("label") or summary, "banner": summary})
                elif shape == "rect":
                    await call_host("host.overlay.show", {"kind": "highlight_rect", "x": params.get("x", 0), "y": params.get("y", 0), "width": params.get("w", 28), "height": params.get("h", 28), "label": params.get("label") or summary, "banner": summary})
            elif mtype == "computer.commands":
                results = []
                for c in (data.get("cmds") or []):
                    cid, line, ok, err = c.get("cmd_id") or str(uuid.uuid4()), (c.get("line") or "").strip(), True, None
                    if mode in ("drive", "background") and line:
                        parts = line.split()
                        verb = parts[0].lower() if parts else ""
                        try:
                            if verb == "click" and len(parts) >= 3:
                                await call_host("host.input.actuate", {"kind": "click", "x": float(parts[1]), "y": float(parts[2]), "backgroundOnly": mode == "background"})
                            elif verb == "scroll" and len(parts) >= 2:
                                delta = -6 if parts[1] == "down" else (6 if parts[1] == "up" else int(parts[1]))
                                await call_host("host.input.actuate", {"kind": "scroll", "deltaY": delta})
                            elif verb == "type" and len(parts) >= 2:
                                await call_host("host.input.actuate", {"kind": "type_text", "text": line[5:].strip('"')})
                            elif verb == "press" and len(parts) >= 2:
                                chord = parts[1].split("+")
                                await call_host("host.input.actuate", {"kind": "hotkey" if len(chord) > 1 else "press_key", "key": chord[-1], "modifiers": chord[:-1]})
                        except Exception as exc:
                            ok, err = False, str(exc)
                    entry = {"cmd_id": cid, "ok": ok, "at": time.time()}
                    if err:
                        entry["error"] = err
                    results.append(entry)
                await send_ff("computer.command.results", session_id, {"results": results})
            elif mtype == "task.updated" and data.get("state") in ("done", "stopped"):
                break
            elif mtype == "error":
                raise RuntimeError(data.get("message") or "Freefall Brain error")
    return {"summary": summary}

async def main():
    loop = asyncio.get_running_loop()
    reader = asyncio.StreamReader()
    await loop.connect_read_pipe(lambda: asyncio.StreamReaderProtocol(reader), sys.stdin)
    async def handle_request(req):
        req_id, method, params = req.get("id"), req.get("method"), req.get("params") or {}
        try:
            if method in ("ping", "agent.status"):
                reply(req_id, {"ok": True, "venv_freefall": VENV_FREEFALL.exists()})
            elif method == "agent.run":
                reply(req_id, await run_agent(params.get("goal", ""), params.get("mode", "guide"), params.get("brainURL") or os.environ.get("FREEFALL_BRAIN_URL", "ws://127.0.0.1:8765/v1/session")))
            elif method == "agent.stop":
                reply(req_id, {"stopped": True})
            else:
                reply(req_id, error={"code": -32601, "message": f"Unknown method: {method}"})
        except Exception as exc:
            reply(req_id, error={"code": -32010, "message": str(exc)})
    try:
        while True:
            raw_line = await reader.readline()
            if not raw_line:
                break
            line = raw_line.decode("utf-8", "replace").strip()
            if not line:
                continue
            msg = json.loads(line)
            if "method" in msg:
                asyncio.create_task(handle_request(msg))
            elif "id" in msg and msg["id"] in _pending_host_calls:
                fut = _pending_host_calls.pop(msg["id"])
                if msg.get("error"):
                    fut.set_exception(RuntimeError(msg["error"].get("message", "host error")))
                else:
                    fut.set_result(msg.get("result"))
    finally:
        if _brain_proc is not None and _brain_proc.poll() is None:
            _brain_proc.terminate()

if __name__ == "__main__":
    asyncio.run(main())
PY
chmod +x "$PLUGIN_DIR/freefall-bridge"

if command -v uv >/dev/null 2>&1; then
    echo "==> Creating isolated .venv via uv..."
    uv venv --python 3.12 "$PLUGIN_DIR/.venv"
    echo "==> Installing upstream Freefall Brain (Python-only, no Swift app / no whisper.cpp)..."
    uv pip install --python "$PLUGIN_DIR/.venv/bin/python" --upgrade "git+$UPSTREAM_GIT"
elif command -v python3 >/dev/null 2>&1; then
    echo "==> Creating isolated .venv via python3..."
    python3 -m venv "$PLUGIN_DIR/.venv"
    echo "==> Installing upstream Freefall Brain..."
    "$PLUGIN_DIR/.venv/bin/pip" install --upgrade "git+$UPSTREAM_GIT"
else
    echo "ERROR: Neither uv nor python3 (3.11+) found." >&2
    exit 1
fi

echo "==> Done! Open Type4U Settings -> Plugins -> Skydive Desktop to switch to Freefall Brain."
