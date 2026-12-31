<p align="center">
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <b>日本語</b> · <a href="README.ko.md">한국어</a>
</p>

<p align="center">
  <img src="docs/images/type4u-icon.png" width="112" height="112" alt="Type4U App Icon" />
</p>

<h1 align="center">Type4U</h1>

<p align="center">
  <strong>話した瞬間に文字になる — ネイティブ macOS 超低遅延音声入力・習慣ペルソナ・デスクトップ操作ハブ</strong>
</p>

<p align="center">
  <a href="https://github.com/code-lixm/type4u/releases/latest"><img src="https://img.shields.io/github/v/release/code-lixm/type4u?label=release&color=0071EC&style=flat-square" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20Universal-0F172A?style=flat-square" alt="macOS 14+ Universal" />
  <img src="https://img.shields.io/badge/Locales-18%20Languages%20Auto-007AFF?style=flat-square" alt="18 Languages Auto" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-16A34A?style=flat-square" alt="MIT License" /></a>
</p>

<p align="center">
  <img src="docs/images/hero-en.jpg" width="100%" alt="Type4U Hero Showcase" />
</p>

**Type4U** は、[joewongjc/type4me](https://github.com/joewongjc/type4me) から独立進化したオープンソース・プライバシー優先のネイティブ Swift macOS 音声入力＆デスクトップ操作アプリです（本体わずか約 **18 MB**、Electron 不使用、履歴・声紋は 100% ローカル保存）。

## 主な特徴

- **18 か国語・タイムゾーン自動適応**：macOS のシステム言語とタイムゾーンから日本語を含む 18 言語を自動検出し（未対応地域は英語へフォールバック）、プレフィックスキャッシュ対応プロンプト・声紋キャリブレーション文・Apple Speech / 多言語 ASR の互換性ガイドを自動で最適化します。
- **デュアルスクリーン対応 Dynamic Island & 60Hz 3D 波形**：MacBook の物理ノッチでは純黒の対称ウイング＋パルス波形、外部モニターではネイティブ WindowServer シャドウ付きのフローティングカプセル＋全幅 3D リボン波形へ自動切替します。
- **物理キーボード検知によるマルチ Mac シーンプリセット**：IOKit で接続中の外付けキーボードや内蔵キーボードを権限不要で検知し、職場・自宅・モバイルの習慣プリセットを自動切替。プリセット一覧は Mac 間で同期しつつ、各 Mac のアクティブ設定は独立保持されます。
- **Voice MBTI 習慣ペルソナ**：入力傾向・時間帯・利用シーンから 4 軸のコミュニケーション傾向を学習し、プロンプトを動的に最適化します。
- **自動昇格ホットワードメモリ（自動 / 手動バッジ＆再置換）**：よく修正する専門用語を承認ポップアップなしで自動昇格。`Auto` / `Manual` バッジで明確に区別し、後からいつでもワンクリックで置換・削除できます。
- **ゼロ遅延バイパス声紋 & ターミナル安全な音声修正**：発話を遅延させずバックグラウンドで本人確認し、言い間違いも `Fn` だけでその場修正（ターミナルでは `Cmd+A` を使わず安全に差分置換）。
- **Apple カレンダー＆リマインダー連携（`Fn + T`）**：EventKit 経由で予定はカレンダー、タスクはリマインダーへ自動振り分けし iCloud 同期します。
- **マイクロカーネルプラグイン & Skydive デスクトップ操作**：`stdio` JSON-RPC 2.0 外部プラグイン対応（[Plugin SDK ガイド](docs/PLUGIN_SDK.en.md)）、35.5 MB のオフライン `TinyASR` プラグイン、画面ハイライトガイドと安全ガードレール付き操作を備えています。

## クイックスタート

1. **[GitHub Releases](https://github.com/code-lixm/type4u/releases)** から `Type4U-v1.0.0-cloud.dmg`（macOS 14+ Universal）をダウンロードし、アプリケーションへ移動してマイクとアクセシビリティ権限を許可します。
2. `Fn` 長押しでスマート入力、`Fn + Space` で質問、`Fn + M` で Mac 操作、`Fn + T` でカレンダー／リマインダー登録、`Fn + Shift` でリアルタイム翻訳、`Fn + Tab` でシーン切替が使えます。

---

詳細は英語のメインドキュメント [README.md](README.md) または [Plugin SDK Guide](docs/PLUGIN_SDK.en.md) をご覧ください。MIT License。
