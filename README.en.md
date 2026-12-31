<p align="center">
  <a href="README.md">简体中文</a> · <b>English</b>
</p>

<p align="center">
  <img src="docs/images/type4u-icon.png" width="112" height="112" alt="Type4U App Icon" />
</p>

<h1 align="center">Type4U</h1>

<p align="center">
  <strong>Hold to Speak. Land Instantly. — Native macOS Voice Input &amp; Desktop Control Hub</strong>
</p>

<p align="center">
  <a href="https://github.com/code-lixm/type4u/releases/latest"><img src="https://img.shields.io/github/v/release/code-lixm/type4u?label=release&color=0071EC&style=flat-square" alt="Latest Release" /></a>
  <a href="https://github.com/code-lixm/type4u/actions/workflows/release.yml"><img src="https://img.shields.io/github/actions/workflow/status/code-lixm/type4u/release.yml?label=auto%20release&style=flat-square" alt="Release CI" /></a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20Universal-0F172A?style=flat-square" alt="macOS 14+ Universal" />
  <img src="https://img.shields.io/badge/Architecture-Swift%20Microkernel-007AFF?style=flat-square" alt="Swift Microkernel" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-16A34A?style=flat-square" alt="MIT License" /></a>
</p>

<p align="center">
  <img src="docs/images/hero-en.jpg" width="100%" alt="Type4U — Hold to Speak. Land Instantly." />
</p>

Most voice input tools force a clunky loop: finish talking, stare at a spinner, and clean up filler words by hand.

**Type4U is built to feel instantaneous and native.** Hold `Fn` and watch a 60Hz 3D twisted waveform bloom as text lands in real time. Misspoke a word? Speak a quick correction without touching Backspace. Need to find a buried button or automate a desktop step? Ask Type4U to highlight it right on your screen or execute it safely — all inside a **~18 MB pure Swift app** with zero Electron bloat and 100% local privacy.

> Type4U evolves independently starting at **`v1.0.0`**, originally forked from [joewongjc/type4me](https://github.com/joewongjc/type4me) (deep gratitude to [@joewongjc](https://github.com/joewongjc) and all upstream contributors).

---

## See the Workflow

<p align="center">
  <img src="docs/images/workflow-en.svg" width="100%" alt="Type4U End-to-End Voice & Desktop Workflow" />
</p>

<p align="center">
  <img src="docs/images/bento-en.jpg" width="100%" alt="Type4U Highlights — Notch Island & 3D Wave, Zero-Lag Voiceprint, Inline Voice Revision, Desktop Guide & Control" />
</p>

---

## What You Can Use Today

### 1. Native macOS Craftsmanship
- **MacBook Notch Dynamic Island**: On notched MacBooks, Type4U fuses seamlessly into the hardware notch with a live 3D waveform and captions — never covering your editor or terminal at the bottom. On external monitors, it floats cleanly top-center and doubles as the live stop/confirm HUD for desktop tasks.
- **60Hz 3D Twisted Ribbon Waveform**: Sculpted crossing luminous ribbons with fine vertical filaments transport voice energy right-to-left — dim and calm during pauses, vivid white-and-cobalt the instant you speak, paired with render-server `CASpringAnimation` transitions.
- **Control Center Menu Bar**: Replaces a flat 17-item menu with a crisp macOS Control Center popover — live status header, 2×2 quick toggle tiles (Voiceprint, Voice Revise, Whisper Boost, Dynamic Island), inline Mic/ASR/LLM pickers, and one-click jumps.

### 2. Zero-Lag Bypass Voiceprint
- **0ms Streaming Pass-Through**: Audio goes straight to ASR with zero buffering delay while speaker verification runs in parallel at stop time.
- **Cross-Session Calibration & Mixed-Speaker Isolation**: A quick guided reading auto-calibrates your threshold for natural day-to-day speech variance; if background TV or someone nearby talks mid-recording, windowed isolation strips only the non-owner segment while preserving your own words. Your voiceprint never leaves your Mac.

### 3. Single-Call Inline Voice Revision (Terminal-Safe)
- **Fix Mistakes Naturally**: Within 60 seconds of dictation, tap your hotkey again and say *"change mane to main"*, *"remove the last sentence"*, or *"undo"* — resolved inside the same IntelliSense LLM call with no extra classifier round trip.
- **Zero `Cmd+A` Accidents in Terminals**: In Rex, Terminal, iTerm2, Warp, and Ghostty, Type4U computes the minimal common prefix and patches only the changed suffix via Backspace + Paste, shows in-place red/blue diffs in History, and feeds corrections into **Forgetting-Curve Hotword Memory**.

### 4. Microkernel Plugin Host & Skydive-Grade Desktop Control
- **`Type4UPluginCore` + Cross-Language `stdio` Plugins**: Seven core capabilities run as unified built-in plugins alongside out-of-process JSON-RPC 2.0 plugins (Rust, Swift, Go, Python, or Blood) with crash isolation, SHA-256 verification, and least-privilege capability checks.
- **Optional External Offline ASR (`Telegram TinyASR`)**: Keep the main bundle light (~18 MB) and install TinyASR as an external plugin (35.5 MB Apache-2.0 model, ~120 MB RAM, native Apple Silicon M1+ NEON, zero Python) with automatic Top 32 hotword biasing.
- **On-Screen Guide & Guarded Desktop Control**:
  - **Guide Mode (Zero Risk)**: Draws click-through electric-blue spotlights and numbered callouts directly over any macOS window without touching your mouse.
  - **Guarded Act Mode**: AX-tree-first element grounding (fast, zero drift, ~80% fewer tokens) with automatic on-demand VLM window screenshots for Canvas/Electron apps, plus live voice steering via `Fn`.
  - **Kernel-Enforced Safety**: Password fields and Keychain apps are unconditionally blocked; destructive, financial, or terminal Enter actions pause for confirmation; pressing `Esc` or moving your mouse immediately trips the hard kill-switch.

### 5. Speed, Power Tools & Resilience
- **Prefix-Cached Prompts (-55% Static Size)**: Invariant instructions live in a byte-identical `system` message for upstream Prefix Cache hits, cutting input tokens in half while adding native app awareness for Rex, T3 Code, Cursor, Windsurf, Claude, and Warp.
- **60fps Virtualized Vocabulary**: Smooth `LazyVGrid` browsing across thousands of hotwords, one-click anomaly cleanup, batch deletion, and hotword-to-pinyin snippet conversion.
- **Daily Productivity Boosters**: Auto-Mode by active app, Voice Scratchpad Inbox when no input is focused, Dynamic Snippet Macros (`{date}`, `{time}`, `{clipboard}`, `{uuid}`), Silent Virtual-Mic Auto-Fallback & Blacklist, and Whisper Boost.
- **Sleep/Wake & Network Self-Healing**: Automatically restores system volume before sleep, heals `CGEventTap` and audio topology on wake, refreshes sockets on Wi-Fi/VPN changes, and backs every session with a 22s stall watchdog.

---

## Type4U `v1.0.0` vs Upstream Type4Me

| Area | Upstream Type4Me | Type4U `v1.0.0` | Real-World Impact |
| --- | --- | --- | --- |
| **Architecture** | Monolithic flow; split 18 MB / 720 MB builds | **Pure Swift microkernel + out-of-process JSON-RPC plugins** | Main app stays ~18 MB; heavy engines stay external & isolated |
| **Desktop Control** | 18 preset Mac Actions | **Skydive kernel primitives + overlay guide + AX/VLM + live steering** | Voice guides & operates macOS apps under kernel safety guardrails |
| **Voiceprint** | Not available | **0ms bypass CAM++ + cross-session calibration + 2.5s isolation** | Filters background voices with zero dictation lag |
| **Spoken Revision** | Separate hotkey; AX-blind apps fail | **Same-hotkey single-call semantic revise + terminal suffix patch** | Natural voice fixes; never sends `Cmd+A` to terminals |
| **HUD & Motion** | Bottom bar only; 7.7Hz 2pt bars | **MacBook Notch Dynamic Island + 60Hz 3D twisted ribbon + springs** | Unobstructed view, crisp dark/bright contrast, silky 60Hz motion |
| **Prompt & Speed** | ~1,970-token single `user` prompt; 200ms chunks | **Prefix-cached `system`/`user` split + 100ms chunks + `<2ms` pinyin** | Half the tokens, faster stop-to-paste turnaround |
| **Offline ASR** | ~720 MB / ~8 GB RAM Python bundle | **External `TinyASR` plugin (35.5 MB / ~120 MB RAM / 32 hotwords)** | Zero Python, native M1+ speed, zero bundle bloat |
| **Menu Bar & UI** | Flat 17-item menu; nested sidebar; chip lag | **Control Center popover + 52pt toolbar + 60fps `LazyVGrid` vocab** | Instant toggles, clean cards, smooth 2,400+ word browsing |
| **Reliability** | Manual recovery after sleep or dead mics | **Auto-Mode, Scratchpad, Macros, Mic Blacklist, Wake Self-Heal** | Ready instantly after lid open; never wedges in Processing |

---

## Quick Start

### 1. Install Prebuilt Universal App
Download `Type4U-v1.0.0-cloud.dmg` from **[GitHub Releases](https://github.com/code-lixm/type4u/releases)** (macOS 14+, Apple Silicon & Intel), drag to Applications, and grant **Microphone** and **Accessibility** access.

> If Gatekeeper prompts on an unsigned/ad-hoc build, right-click → Open, or run once:
> ```bash
> xattr -cr /Applications/Type4U.app
> ```

### 2. Optional: Install the External `TinyASR` Offline Plugin (35.5 MB)
```bash
CARGO_BUILD_JOBS=1 bash scripts/build-tinyasr-plugin.sh
```

### 3. Build & Test from Source (Single-Core Friendly)
```bash
git clone https://github.com/code-lixm/type4u.git
cd type4u
nice -n 10 swift test -j 1
nice -n 10 env SWIFT_BUILD_JOBS=1 APP_VERSION=1.0.0 VARIANT=cloud ARCH=universal bash scripts/package-app.sh
```

### 4. Automated GitHub Releases (`v1.0.0+`)
Push a tag or trigger **Actions → Release Type4U → Run workflow** to automatically test, build, package `Type4U-v1.0.0-cloud.dmg` + `.zip` + `SHA256SUMS.txt`, and publish a GitHub Release:
```bash
git tag v1.0.0 && git push origin v1.0.0
```

---

## Credits & License

- **Upstream**: [joewongjc/type4me](https://github.com/joewongjc/type4me) — thanks to [@joewongjc](https://github.com/joewongjc) and all upstream contributors.
- **Open-Source Ecosystem**: [Telegram TinyASR](https://github.com/dkaraush/tinyasr) · [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) · [SenseVoice](https://github.com/FunAudioLLM/SenseVoice) · [Qwen3-ASR](https://github.com/QwenLM/Qwen3-ASR)
- **License**: [MIT License](LICENSE)
