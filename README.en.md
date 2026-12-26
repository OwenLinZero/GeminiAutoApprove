# GeminiAutoApprove

[中文](README.md) | English

A native Swift macOS menu bar app for Apple Silicon Macs that automatically approves pending permission cards in Gemini Desktop Task conversations while monitoring is active, including idle-gated multi-conversation auto-switching and guaranteed return.

> The current version (`0.1.6`, Build `23`) adds compatibility for the flattened transcript layout in Gemini Desktop `1.159.5` while keeping legacy table-layout matching as the priority (#28 / PR #30). While monitoring is enabled, it automatically approves pending Gemini permission and confirmation cards that pass double-read verification: Simplified Chinese Allow/Cancel/Reject cards, English `Deny`/`Allow` cards (plus inferred compatibility for `Cancel`/`Allow`), Chinese `继续`/`停止` and English `Continue`/`Stop` cards, and both Chinese and English 3-button MCP authorization cards—including collapsed Chinese 3-button cards that carry a leading detail-disclosure button (strictly targeting **Allow once** / `允许一次` and never **Always allow** / `始终允许`). It also strengthens authorization button uniqueness checks, command-body validation and pre-press double-reads, redraw deduplication and prior-card retirement verification, and Accessibility attribute read-error handling, alongside active cooldown-expiry wakeup, same-window cross-session deduplication, stale-card blocking during switches, safe abort on external switches, low-frequency `AXObserver` backoff reconnection, automatic capacity and press-failure alert clearing, `0.3s` deactivation wakeup and 5-second background polling, zero-interruption foreground handling (`>= 30s` idle fallback), 3-tier exponential backoff (`15s → 120s → 600s` cap), and local-time logging (127 XCTests). To observe without clicking or switching conversations, launch from Terminal with `--dry-run`. See [CHANGELOG.md](CHANGELOG.md) for full release history.
>
> **UI Language & Verification Note**: Card detection currently relies on the Simplified Chinese Gemini Desktop waiting marker (`正在等待输入`). A full English Gemini Desktop UI (where the waiting marker itself changes) is not yet supported. On Gemini `1.159.5.1849`, read-only checks have verified the Welcome/Home screen (`10/10` subscriptions), an existing opened `table`-layout conversation (`14/14` subscriptions), and offline simulation tests based on the sanitized flattened AX structure; **a live active `flat` conversation layout, live automated clicking on the new layout, and live natural card retirement shapes have not yet been verified on a device**. The Chinese 3-button layout with a leading detail-disclosure button is scoped to the captured collapsed structure and verified via unit tests. English `Cancel`/`Allow` is inferred compatibility; the English 3-button MCP card (`Don't allow` / `Allow once` / `Always allow`) has been verified via read-only Accessibility probing rather than live automated clicking.

## Features

- **One-Click Toggle & Timed Sessions**: Starts paused by default; toggle monitoring from the menu bar or with `⌃⇧⌘A`. Supports 15 minutes, 1 hour, 6 hours, 12 hours, 24 hours, or Always On, with automatic pause when the timer expires.
- **Event-Driven Approval with Safety Checks**: Driven by macOS Accessibility (`AXObserver`) notifications. Performs double-read verification of exact card text, full tool authorization prompts, authorization control type, target button identifier, expected label, and button availability before clicking. Three-button MCP cards (including collapsed Chinese cards with a leading detail-disclosure button) strictly click one-time approval (`Allow once` / `允许一次`) and never permanently allowlist tools. Incomplete, duplicate, cross-language mixed, extra unknown buttons, unverified disclosure layouts, and Accessibility attribute read anomalies are rejected or safely routed to bounded transient retries. Includes a 1.5s cooldown with active expiry wakeup, single-attempt deduplication, same-window cross-session protection, prior-message retirement checks, and bounded short-delay retries (`0.3s` / `0.6s` / `1.2s`).
- **Multi-Conversation Auto-Switch Without Focus Stealing**: Performs bounded read-only scans of the sidebar (up to 12 pinned + top 5 unpinned rows, hard cap 20 rows) and deduplicates by stable session ID. When Gemini is in the background or occluded, wakes in `0.3s` on deactivation and polls every 5 seconds to auto-switch and approve (never forcing Gemini to the foreground); when frontmost, never interrupts active use and falls back only when keyboard/mouse input is idle for `>= 30s`. Blocks stale cards during switch/return transitions, awaits card retirement before returning, aborts safely on external switches during approval or retirement, and applies 3-tier exponential backoff (`15s → 120s → 600s` cap) for false-flag or manual-attention sessions without blocking other tasks.
- **Unattended Reliability Guardrails**: Single-instance process lock prevents duplicate approvals across multiple launches; a 5-second Accessibility health check with low-frequency `AXObserver` backoff reconnection and explicit alert indicators surface revoked permissions, failed `AXPress` calls, or unresolved capacity limits, automatically clearing press-failure and capacity alerts once recovered.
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
