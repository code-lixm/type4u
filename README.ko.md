<p align="center">
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.ja.md">日本語</a> · <b>한국어</b>
</p>

<p align="center">
  <img src="docs/images/type4u-icon.png" width="112" height="112" alt="Type4U App Icon" />
</p>

<h1 align="center">Type4U</h1>

<p align="center">
  <strong>말하는 즉시 입력되는 네이티브 macOS 초저지연 음성 입력·습관 페르소나·데스크톱 제어 허브</strong>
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

**Type4U**는 [joewongjc/type4me](https://github.com/joewongjc/type4me)에서 독립적으로 발전한 오픈소스·프라이버시 중심 네이티브 Swift macOS 음성 입력 및 데스크톱 제어 앱입니다(약 **18 MB** 초경량, Electron 없음, 기록 및 성문 100% 로컬 저장).

## 주요 기능

- **18개 언어 및 시간대 자동 적응**: macOS 시스템 언어와 시간대를 감지해 한국어 포함 18개 주요 언어를 자동 지원하며(미지원 지역은 영어로 기본 폴백), 프리픽스 캐시 프롬프트·성문 보정 문장·Apple Speech 및 다국어 ASR 호환성 안내를 자동으로 맞춰줍니다.
- **듀얼 디스플레이 Dynamic Island & 60Hz 3D 웨이브**: MacBook 물리 노치에서는 순흑 대칭 윙과 펄스 파형으로, 외장 모니터에서는 WindowServer 네이티브 그림자가 적용된 플로팅 캡슐과 와이드 3D 리본 파형으로 자동 전환됩니다.
- **물리 키보드 감지 & 멀티 Mac 씬 프리셋 동기화**: IOKit으로 외장/내장 키보드를 권한 없이 감지해 사무실·집·휴대용 습관을 자동 전환합니다. 프리셋 목록은 Mac 간 동기화되면서 각 Mac의 현재 활성 프리셋은 독립 유지됩니다.
- **Voice MBTI 습관 페르소나**: 발화 패턴·활동 시간대·환경 맥락을 분석해 4축 커뮤니케이션 성향을 학습하고 동적 프롬프트에 반영합니다.
- **자동 승격 핫워드 메모리(`Auto`/`Manual` 구분 및 재교체)**: 반복 교정된 전문 용어를 확인 팝업 없이 자동 승격하며, `Auto`와 `Manual` 배지로 명확히 구분해 언제든 인라인 재교체 또는 삭제가 가능합니다.
- **0ms 바이패스 성문 필터 & 터미널 안전 음성 수정**: 실시간 받아쓰기 지연 없이 배경 화자를 걸러내고, 방금 말한 오타도 `Fn`으로 즉시 수정합니다(터미널에서는 `Cmd+A` 없이 최소 백스페이스로 안전 치환).
- **Apple 캘린더 & 미리 알림 연동 (`Fn + T`)**: EventKit으로 일정은 캘린더, 할 일은 미리 알림에 자동 분류 기록하고 iCloud로 동기화합니다.
- **마이크로커널 플러그인 & Skydive 데스크톱 제어**: `stdio` JSON-RPC 2.0 외부 플러그인([Plugin SDK 가이드](docs/PLUGIN_SDK.en.md)), 35.5 MB 오프라인 `TinyASR` 플러그인, 화면 하이라이트 가이드 및 안전 가드레일 제어를 제공합니다.

## 빠른 시작

1. **[GitHub Releases](https://github.com/code-lixm/type4u/releases)**에서 `Type4U-v1.0.0-cloud.dmg`(macOS 14+ Universal)를 다운로드해 응용 프로그램에 넣고 마이크 및 손쉬운 사용 권한을 허용하세요.
2. `Fn` 길게 누르기(스마트 입력), `Fn + Space`(무엇이든 질문), `Fn + M`(Mac 제어), `Fn + T`(캘린더/할 일), `Fn + Shift`(실시간 번역), `Fn + Tab`(씬 전환).

---

전체 문서는 기본 영문 [README.md](README.md) 및 [Plugin SDK Guide](docs/PLUGIN_SDK.en.md)를 참고하세요. MIT License.
