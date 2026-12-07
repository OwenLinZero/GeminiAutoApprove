# GeminiAutoApprove

面向 Apple 芯片 Mac 的原生 Swift 菜单栏工具，在开启监听且未超时的时段内，自动全量通过 Gemini Desktop Task 对话中出现的待确认授权卡片。

> 当前版本（`0.1.0` 构建 `15`）开启监听后会自动点击所有通过二次校验的 Gemini 审批卡片（支持多对话后台并发防抢焦自动切回）；如需只读观察，可在终端传入 `--dry-run` 启动。

## 功能

- **一键开关与定时监听**：应用启动默认暂停；菜单栏或快捷键 `⌃⇧⌘A` 启停监听，支持 15 分钟、1 小时、6 小时、12 小时、24 小时和一直开启，到期自动暂停。
- **全量自动审批与安全保护**：事件驱动监听（`AXObserver`），执行前二次读取校验卡片内容与按钮可用性，内置 1.5 秒冷却、单次尝试去重、原消息结束状态复核，以及瞬时重绘时的有限次短延迟补扫（`0.3s` / `0.6s` / `1.2s`）。
- **多对话并发防抢焦自动切回**：左侧栏有界只读监听后台待审批会话，基于稳定会话 ID 去重；仅在 Gemini 非前台或前台键鼠空闲 `>= 3.0` 秒时自动切换审批并在处理或超时后切回原会话，内置单会话 10 秒防乒乓冷却且绝不强拉窗口到前台。
- **脱敏日志与样式采样**：菜单可直接打开本地运行日志与脱敏卡片样本，不记录原始命令、会话标题和参数内容。

## 安装（推荐）

1. 前往 [GitHub Releases](https://github.com/OwenLinZero/GeminiAutoApprove/releases) 下载最新 `.dmg` 安装包。
2. 打开 `.dmg`，将 `GeminiAutoApprove.app` 拖入「应用程序」（如已有旧版请先退出并替换）。
3. 打开应用后，首次点击「开启监听」时按提示在「系统设置 → 隐私与安全性 → 辅助功能」中授予权限，再重新开启监听。

> 注：当前发布包使用本地 ad-hoc 签名，首次打开若 macOS 提示无法验证开发者，请在「系统设置 → 隐私与安全性」中允许打开，或右键应用选择「打开」。

## 从源码构建

需要 Apple 芯片 Mac、Gemini Desktop，以及提供 Swift 5.9 或更新版本的 Xcode 工具链。

```bash
git clone https://github.com/OwenLinZero/GeminiAutoApprove.git
cd GeminiAutoApprove
swift test
./scripts/build_app.sh
```

脚本生成 `.build/GeminiAutoApprove.app`。退出正在运行的旧版，再将生成的 App 放入「应用程序」并打开。

## 使用

1. 在菜单栏选择运行时长，点击「开启监听」（或按 `⌃⇧⌘A`）。
2. Gemini Desktop 弹出待确认授权卡片后，工具会自动完成校验并点击「允许」。
3. 按 `⌃⇧⌘M` 可快速打开菜单，查看剩余时长、打开日志/卡片样本、暂停监听或退出。
4. 仅需只读观察时，可通过命令行运行：`swift run GeminiAutoApprover --dry-run`。

## 反馈

请在 GitHub Issues 中附上 macOS、Gemini Desktop 和 App 版本，以及出现问题时的操作步骤。分享前请移除日志或截图中的账号、路径、仓库名和请求参数。

## 许可证

本项目采用 [MIT License](LICENSE) 开源许可。开启监听后工具会自动允许待确认的授权卡片，请在使用前自行评估操作风险。
