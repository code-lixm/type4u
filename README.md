<p align="center">
  <b>English</b> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a>
</p>

<p align="center">
  <img src="docs/images/type4u-icon.png" width="112" height="112" alt="Type4U App Icon" />
</p>

<h1 align="center">Type4U</h1>

<p align="center">
  <strong>Hold to Speak. Land Instantly. — Native macOS Voice Input, Habit Persona &amp; Desktop Control Hub</strong>
</p>

<p align="center">
  <a href="https://github.com/code-lixm/type4u/releases/latest"><img src="https://img.shields.io/github/v/release/code-lixm/type4u?label=release&color=0071EC&style=flat-square" alt="Latest Release" /></a>
  <a href="https://github.com/code-lixm/type4u/actions/workflows/release.yml"><img src="https://img.shields.io/github/actions/workflow/status/code-lixm/type4u/release.yml?label=auto%20release&style=flat-square" alt="Release CI" /></a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20Universal-0F172A?style=flat-square" alt="macOS 14+ Universal" />
  <img src="https://img.shields.io/badge/Locales-18%20Languages%20Auto-007AFF?style=flat-square" alt="18 Languages Auto" />
  <img src="https://img.shields.io/badge/Architecture-Swift%20Microkernel-007AFF?style=flat-square" alt="Swift Microkernel" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-16A34A?style=flat-square" alt="MIT License" /></a>
</p>

<p align="center">
  <img src="docs/images/hero-en.jpg" width="100%" alt="Type4U — Hold to Speak. Land Instantly." />
</p>

Most voice input tools force a clunky loop: finish talking, stare at a spinner, and clean up filler words by hand.

**Type4U is engineered to feel instantaneous, adaptive, and unmistakably native.** Hold `Fn` and watch a 60Hz 3D twisted waveform bloom as text lands in real time. Misspoke a word? Speak a quick correction without touching Backspace. Plug in your office mechanical keyboard? Type4U senses the hardware and switches to your work habits automatically. Need to find a buried button or schedule a meeting? Ask Type4U to highlight it on screen, write directly into Apple Calendar/Reminders, or execute safely under kernel guardrails — all inside a **~18 MB pure Swift app** with zero Electron bloat and 100% local privacy.

> Type4U evolves independently starting at **`v1.0.0`**, originally evolved from [joewongjc/type4me](https://github.com/joewongjc/type4me) (deep gratitude to [@joewongjc](https://github.com/joewongjc) and all upstream contributors).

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

### 1. Native macOS Craftsmanship & Dual-Screen Dynamic Island
- **Hardware-Aware Dynamic Island**: Automatically distinguishes a MacBook's **physical camera notch** (pure `#000000` top-fused twin wings with zero-haze symmetrical pulse filaments) from a **flat external display** (floating obsidian glass pill with macOS WindowServer native shadow and full-width 60Hz 3D Möbius double-ribbon waveform).
- **Control Center Menu Bar**: Replaces flat legacy menus with a frosted `.ultraThinMaterial` macOS Control Center popover — live status header, 2×2 quick toggle tiles, inline Mic/ASR/LLM/Scene selectors, and one-click jumps.
- **Smart Adaptive Whisper Boost**: Tracks ambient room noise automatically (default `Auto`), smoothly boosting whispered or late-night (`22:00–07:00`) speech while staying strictly at `1.0×` during normal speech and never amplifying fan noise.

### 2. Global 18-Locale & Timezone Auto-Adaptation
- **Automatic Locale & Timezone Sensing**: Detects your language & country across **18 mainstream locales** (`English`, `简体中文`, `繁體中文`, `日本語`, `한국어`, `Español`, `Français`, `Deutsch`, `Português`, `Italiano`, `Русский`, `العربية`, `हिन्दी`, `ไทย`, `Tiếng Việt`, `Bahasa Indonesia`, `Türkçe`, `Nederlands`), falling back cleanly to **English** whenever unmatched.
- **End-to-End Prompt, Plugin & Model Awareness**: Switches prefix-cached system prompts, inline revision prompts, Voice MBTI style directives, Skydive desktop planner output, voiceprint calibration reading passages, Apple Speech / TinyASR defaults, and surfaces live **ASR language compatibility advisories** in Settings.

### 3. Voice MBTI Habit Persona & Hardware-Keyboard Scene Presets
- **Voice MBTI Habit Engine**: Builds a privacy-safe 4-axis communication persona (`E/I`, `N/S`, `T/F`, `J/P`) from your dictation rhythm, active hours, zero-permission environment context, and config switches — injected dynamically outside the cached system prefix so LLM polishing gets sharper over time without breaking prefix caching.
- **Multi-Mac Synced Scene Presets (Per-Mac Independent Active State)**: Your preset library (`Office Desk`, `Home Study`, `Portable Laptop`, plus custom presets) syncs across all your Macs while each Mac remembers its own active preset independently.
- **Zero-Permission Physical Keyboard Auto-Switch**: Uses macOS IOKit HID to detect external USB/Bluetooth keyboards (e.g., mechanical keyboard at work vs built-in MacBook keyboard on the road) and switches habits automatically — plus `Fn + Tab` manual cycling.

### 4. Auto-Promoted Forgetting-Curve Hotwords (Auto vs Manual)
- **Zero-Friction Auto-Promotion**: Repeatedly corrected jargon and proper nouns automatically promote into active ASR hotwords once they reach threshold — no confirmation popups interrupting your flow.
- **Clear `Auto` vs `Manual` Badges & Secondary Replacement**: Every hotword is clearly tagged as **Auto** or **Manual**. Spot an auto-promoted term you want to refine? Edit/replace it inline anytime — Type4U records the original form and converts it to a **Manual** override cleanly.

### 5. Zero-Lag Voiceprint, Inline Voice Revision & Native EventKit
- **0ms Bypass Voiceprint**: Audio streams directly to ASR with zero buffering lag while parallel CAM++ speaker verification and 2.5s windowed isolation filter out background TV or colleagues without clipping your own voice.
- **Terminal-Safe Inline Voice Revision**: Within 60s of dictation, tap `Fn` again and say *"change mane to main"* or *"undo"* inside the same IntelliSense LLM call — computes minimal common prefix and patches terminals (`Rex`, `Terminal`, `iTerm2`, `Warp`, `Ghostty`) via Backspace + Paste without ever sending `Cmd+A`.
- **Native Apple Calendar & Reminders (`Fn + T`)**: Built-in **Todo & Calendar** mode parses natural dates/times and routes meetings/events to Apple Calendar and tasks to Apple Reminders via native EventKit (with iCloud sync to iPhone/iPad).

### 6. Microkernel Plugin Host, External SDK & Skydive Desktop Control
- **`Type4UPluginCore` + Cross-Language `stdio` Plugins**: 9 built-in capabilities plus out-of-process JSON-RPC 2.0 plugins (Rust, Swift, Python, Go, Blood) with crash isolation and least-privilege kernel checks. Read the **[Plugin SDK Guide](docs/PLUGIN_SDK.en.md)** ([中文版](docs/PLUGIN_SDK.md)).
- **Optional External `TinyASR` Offline Plugin (35.5 MB)**: Zero Python, ~120 MB RAM, native Apple Silicon NEON, Top-32 hotword biasing — kept outside the ~18 MB core bundle.
- **Skydive Desktop Guide & Guarded Control**: AX-tree-first element grounding + on-demand VLM screenshots, click-through screen highlight guides, live voice steering (`Fn`), unconditional password-field blocking, and instant `Esc`/mouse emergency stop.

---

## Ergonomic `Fn` Hotkey Layout

| Mode | Primary Hotkey | Backup Toggle | What It Does |
| --- | --- | --- | --- |
| **Intelli Sense** | Hold `Fn` | `⌥1` | Everyday smart dictation + inline voice revision |
| **Ask Anything** | `Fn + Space` | `⌥2` | Ask about selected text or speak any question |
| **Mac Action** | Hold `Fn + M` | `⌥3` | Open apps (EN/CN names), system controls, desktop guide |
| **Todo & Calendar** | Hold `Fn + T` | `⌥4` | Auto-write Apple Calendar events & Reminders or check schedule |
| **Translation** | Hold `Fn + Shift` | `⌥5` | Real-time bidirectional translation (18 languages) |
| **Scene Cycle** | `Fn + Tab` | Auto by keyboard | Cycle synced workspace scene presets |
| **Polish / Prompt / Deliver / Quick** | `Fn + W` / `P` / `D` / `Q` | — | One-hand mnemonic shortcuts (customizable in Settings) |

---

## Type4U `v1.0.0` vs Upstream Type4Me

| Area | Upstream Type4Me | Type4U `v1.0.0` | Real-World Impact |
| --- | --- | --- | --- |
| **Architecture** | Monolithic flow; split 18 MB / 720 MB builds | **Pure Swift microkernel + cross-language `stdio` JSON-RPC plugins + Plugin SDK** | Core app stays ~18 MB; heavy engines stay external & crash-isolated |
| **Global Multi-Locale** | ZH/EN only; hardcoded CN defaults | **18-locale system/timezone auto-detection + EN fallback + ASR compatibility matrix** | Native prompts, calibration & engine advisories worldwide |
| **Personalization & Sync** | Static global settings across Macs | **Voice MBTI dynamic persona + IOKit keyboard-sensed multi-Mac scene presets** | Office Mac & Home Mac keep independent habits; prompts adapt to you |
| **Hotword Memory** | Manual confirmation popups | **Zero-friction auto-promotion + `Auto`/`Manual` badges + inline secondary replacement** | Zero interruptions; full visibility & instant override |
| **Desktop & Schedule** | 18 preset Mac Actions | **Skydive AX/VLM guide & guarded act + native EventKit Calendar & Reminders + CN/EN app launch** | Guide/operate macOS apps and manage iCloud schedules by voice |
| **Voiceprint** | Not available | **0ms bypass CAM++ + cross-session calibration + 2.5s anti-false-cut isolation** | Blocks background voices with zero dictation lag |
| **Spoken Revision** | Separate hotkey; AX-blind apps fail | **Same-hotkey single-call semantic revise + terminal-safe Backspace suffix patch** | Fix mistakes naturally; never triggers `Cmd+A` in terminals |
| **HUD & Menu Bar** | Bottom bar + flat 17-item menu | **Dual-screen Dynamic Island (notch wings vs external 3D wave pill) + Control Center popover** | Unobstructed view, WindowServer crisp shadows, silky 60Hz motion |
| **Prompt & Speed** | ~1,970-token single `user` prompt | **Prefix-cached `system`/`user` split (-55% static size) + 100ms chunks + `<2ms` pinyin** | Half the tokens, faster stop-to-paste turnaround |
| **Resilience** | Manual recovery after sleep/bad mics | **Smart Adaptive Whisper Boost + mic blacklist + sleep/wake self-heal + 22s watchdog** | Instant wake-up response; never wedges in Processing |

---

## Quick Start

### 1. Install Prebuilt Universal App
Download `Type4U-v1.0.0-cloud.dmg` from **[GitHub Releases](https://github.com/code-lixm/type4u/releases)** (macOS 14+, Apple Silicon & Intel), drag to Applications, and grant **Microphone** and **Accessibility** permissions.

> If Gatekeeper prompts on an ad-hoc build, right-click → Open, or run once:
> ```bash
> xattr -cr /Applications/Type4U.app
> ```

### 2. Optional: Build & Install the External `TinyASR` Offline Plugin (35.5 MB)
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
Push a tag (`git tag v1.0.0 && git push origin v1.0.0`) or run **Actions → Release Type4U → Run workflow** to automatically test, build, package `Type4U-v1.0.0-cloud.dmg` + `.zip` + `SHA256SUMS.txt`, and publish a GitHub Release.

---

## Credits & License

- **Upstream**: [joewongjc/type4me](https://github.com/joewongjc/type4me) — deep appreciation to [@joewongjc](https://github.com/joewongjc) and all upstream contributors.
- **Open-Source Ecosystem**: [Telegram TinyASR](https://github.com/dkaraush/tinyasr) · [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) · [SenseVoice](https://github.com/FunAudioLLM/SenseVoice) · [Qwen3-ASR](https://github.com/QwenLM/Qwen3-ASR)
- **License**: [MIT License](LICENSE)
