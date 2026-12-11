# GeminiAutoApprove

[中文](README.md) | English

A native Swift macOS menu bar app for Apple Silicon Macs that automatically approves pending permission cards in Gemini Desktop Task conversations while monitoring is active, including idle-gated multi-conversation auto-switching and guaranteed return.

> The current version (`0.1.3`, Build `20`) automatically clicks **Allow** / **Continue** on all Gemini permission and confirmation cards that pass double-read verification (including standard Allow/Cancel/Reject cards plus both Chinese `继续`/`停止` and English `Continue`/`Stop` cards), automatically clears stale press-failure (`-25204`) orange alerts once the card retires or a subsequent press succeeds, and includes `0.3s` deactivation wakeup and 5-second background polling when Gemini is in the background/occluded, zero-interruption foreground handling (`>= 30s` idle fallback), card-retirement waiting before returning, 3-tier exponential backoff (`15s → 120s → 600s` cap) for false-flag or manual-attention sessions without blocking other tasks, and local-time logging (62 XCTests). To observe without clicking or switching conversations, launch from Terminal with `--dry-run`. See [CHANGELOG.md](CHANGELOG.md) for full release history.
>
> **UI Language Note**: Approval card recognition is verified against the Simplified Chinese Gemini Desktop UI (`允许` / `正在等待输入`) as well as mixed-language `Continue` / `Stop` confirmation cards (`tab_stop_Continue` / `tab_stop_Stop` with `正在等待输入`). Adapting to a full English Gemini Desktop UI (where the waiting label itself changes) still requires verifying against a full English Accessibility (AX) tree separately.

## Features

- **One-Click Toggle & Timed Sessions**: Starts paused by default; toggle monitoring from the menu bar or with `⌃⇧⌘A`. Supports 15 minutes, 1 hour, 6 hours, 12 hours, 24 hours, or Always On, with automatic pause when the timer expires.
- **Event-Driven Approval with Safety Checks**: Driven by macOS Accessibility (`AXObserver`) notifications. Performs double-read content verification and button availability checks before clicking, with a 1.5s cooldown, single-attempt deduplication, retirement confirmation on prior messages, and bounded short-delay retries (`0.3s` / `0.6s` / `1.2s`) during transient UI redraws.
- **Multi-Conversation Auto-Switch Without Focus Stealing**: Performs bounded read-only scans of the sidebar (up to 12 pinned + top 5 unpinned rows, hard cap 20 rows) and deduplicates by stable session ID. When Gemini is in the background or occluded, wakes in `0.3s` on deactivation and polls every 5 seconds to auto-switch and approve (never forcing Gemini to the foreground); when frontmost, never interrupts active use and falls back only when keyboard/mouse input is idle for `>= 30s`. Awaits card retirement before returning to the original conversation, applies 3-tier exponential backoff (`15s → 120s → 600s` cap) for false-flag or manual-attention sessions without blocking other tasks, and aborts immediately on user activity.
- **Unattended Reliability Guardrails**: Single-instance process lock prevents duplicate approvals across multiple launches; a 5-second Accessibility health check and explicit alert indicator surface revoked permissions, failed `AXPress` calls, or unresolved capacity limits instead of showing a false green state.
- **Redacted Logs & Card Samples**: Open local activity logs (formatted in local time `yyyy-MM-dd HH:mm:ss`) and redacted card structure samples directly from the menu bar. Raw commands, conversation titles, message bodies, and arguments are never logged.

## Installation (Recommended)

1. Download the latest `.dmg` from [GitHub Releases](https://github.com/OwenLinZero/GeminiAutoApprove/releases) (Apple Silicon / macOS 13+).
2. Open the `.dmg` and drag `GeminiAutoApprove.app` into **Applications** (quit and replace any older version first).
3. Launch the app. When clicking **Start Monitoring** for the first time, grant Accessibility permission in **System Settings → Privacy & Security → Accessibility**, then enable monitoring again.

> Note: Release builds use local ad-hoc signing. If macOS warns about an unverified developer on first launch, allow it in **System Settings → Privacy & Security** or right-click the app and choose **Open**. After upgrading to a new build, re-enable the Accessibility toggle if macOS invalidates the previous signature.

## Build from Source

Requires an Apple Silicon Mac, Gemini Desktop, and Xcode Command Line Tools with Swift 5.9 or later.

```bash
git clone https://github.com/OwenLinZero/GeminiAutoApprove.git
cd GeminiAutoApprove
swift test
./scripts/build_app.sh
```

The script outputs `.build/GeminiAutoApprove.app`. Quit any running older build, copy the new app into **Applications**, and open it.

## Usage

1. Choose a monitoring duration from the menu bar and start monitoring (or press `⌃⇧⌘A`).
2. Whenever Gemini Desktop displays a pending permission card, the app verifies and clicks **Allow**. Background conversations needing attention are automatically switched, approved, and returned once idle-gate conditions are met.
3. Press `⌃⇧⌘M` to open the control menu near the cursor to check remaining time, open logs or card samples, pause, or quit.
4. For read-only observation (zero clicks and zero sidebar switches), run: `swift run GeminiAutoApprover --dry-run`.

## Feedback

Please open a GitHub Issue with your macOS, Gemini Desktop, and app versions along with reproduction steps. Remove any account names, local paths, repository names, or request arguments from logs or screenshots before sharing.

## Community

- [LINUX DO](https://linux.do) — A new ideal tech community for developers and AI builders.

## License

Licensed under the [MIT License](LICENSE). Because this tool automatically approves pending permission cards while monitoring is enabled, please evaluate the operational risk before use.
