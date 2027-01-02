# GeminiAutoApprove

[中文](README.md) | English

A native Swift macOS menu bar app for Apple Silicon Macs that automatically approves pending permission cards in Gemini Desktop Task conversations while monitoring is active, including idle-gated multi-conversation auto-switching and guaranteed return.

> The current version (`0.1.7`, Build `24`) builds on `0.1.6` (flattened transcript support for Gemini Desktop `1.159.5` with legacy table-layout priority) by fixing false-positive table-layout retirement blocks and preventing the `More actions` toolbar at the bottom of completed replies from blocking subsequent approvals (PR #32). While monitoring is enabled, it automatically approves pending Gemini permission and confirmation cards that pass double-read verification: Simplified Chinese Allow/Cancel/Reject cards, English `Deny`/`Allow` cards (plus inferred compatibility for `Cancel`/`Allow`), Chinese `继续`/`停止` and English `Continue`/`Stop` cards, and both Chinese and English 3-button MCP authorization cards—including collapsed Chinese 3-button cards that carry a leading detail-disclosure button (strictly targeting **Allow once** / `允许一次` and never **Always allow** / `始终允许`). PR #32 recognizes verified native step-disclosure buttons and completed-reply `More actions` toolbars in table layout, strengthens descendant scans for residual authorization controls inside text containers, recognizes Markdown table attachments so attachment placeholders are not misclassified as final reply text, and preserves `flat`-layout retirement semantics, duplicate-click protection, and the allow-once policy (17 new regression tests, 144 XCTests total). To observe without clicking or switching conversations, launch from Terminal with `--dry-run`. See [CHANGELOG.md](CHANGELOG.md) for full release history.
>
> **UI Language & Verification Note**: Card detection currently relies on the Simplified Chinese Gemini Desktop waiting marker (`正在等待输入`). A full English Gemini Desktop UI (where the waiting marker itself changes) is not yet supported. All 144 XCTests and targeted AX diagnostics have passed; however, **live continuous multi-step auto-approval has not yet completed end-to-end on-device verification, and unverified variants such as the 5-button `Regenerate` action bar and English disclosure states may still require manual confirmation**. Live active `flat` conversation layouts, live automated clicking and natural retirement shapes on the new layout, inferred English `Cancel`/`Allow` compatibility, and live clicking of the English 3-button MCP card also remain unverified on device; do not treat current tests as covering every possible UI variant.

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
