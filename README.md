# GeminiAutoApprove

面向 Apple 芯片 Mac 的 Swift 菜单栏工具，用来观察 Gemini Desktop Task 中出现的授权卡片。

> 当前为只读开发预览。你可以定时观察授权请求并查看本机日志，审批仍在 Gemini 中手动完成。

## 功能

- 用菜单栏开关启动或暂停监听，应用启动时默认暂停。
- 选择监听时长，包括 15 分钟、1 小时、6 小时、12 小时、24 小时和一直开启。
- 记录 MCP、终端联网、本地命令、对外发送与变更等授权卡片的分类或候选状态。
- 从菜单打开本地日志和脱敏卡片样本。

## 从源码构建

需要 Apple 芯片 Mac、Gemini Desktop，以及提供 Swift 5.9 或更新版本的 Xcode 工具链。

```bash
git clone https://github.com/OwenLinZero/GeminiAutoApprove.git
cd GeminiAutoApprove
swift test
./scripts/build_app.sh
```

脚本生成 `.build/GeminiAutoApprove.app`。退出正在运行的旧版，再将生成的 App 放入「应用程序」并打开。启动监听时，按提示在「系统设置 → 隐私与安全性 → 辅助功能」中授权，然后重新开启监听。

## 使用

1. 在菜单栏选择运行时长，点击「开启监听」。也可以按 `⌃⇧⌘A`。
2. 在 Gemini Desktop 的 Task 中查看授权卡片，并在 Gemini 中做出决定。
3. 用 `⌃⇧⌘M` 打开菜单，查看日志、暂停或退出。

## 反馈

请在 GitHub Issues 中附上 macOS、Gemini Desktop 和 App 版本，以及出现问题时的操作步骤。分享前请移除日志或截图中的账号、路径、仓库名和请求参数。

## 许可证

开源许可证待项目维护者确定。
