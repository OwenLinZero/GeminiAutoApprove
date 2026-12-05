# GeminiAutoApprover

## 项目目标

面向 Apple Silicon（M4）的 macOS 原生 Swift 菜单栏应用。用户主动启用后，应用按配置识别 Gemini Desktop 的 Task 对话流中正在等待确认的内嵌授权卡片并触发允许操作。Phase 1 的目标覆盖这类卡片，包括 MCP 或联网请求的确认场景。

## Phase 0 · 无障碍树探测

`Package.swift` 定义无第三方依赖的 `AXProbe` 命令行目标，源文件为 `Tools/AXProbe/main.swift`。运行环境需要 Swift 5.9 或更新版本和 macOS SDK。打开 Gemini Desktop 后，在终端进入仓库根目录并运行以下命令。

```sh
swift run AXProbe
```

1. 探针通过 `AXIsProcessTrustedWithOptions` 检查当前进程的辅助功能权限。若权限缺失，按系统提示进入「系统设置 → 隐私与安全性 → 辅助功能」启用运行命令的终端应用，必要时重新打开终端，再执行同一命令。
2. 看到 `5…` 后切到 Gemini。若待测确认提示已经出现，保持其可见，直到终端显示报告路径。探针在倒计时结束时查找目标进程。
3. 报告写入项目根目录下的 `probe_output/ax_tree.txt`。文件包含抓取时间、进程名、Bundle ID、应用版本、PID、权限状态、窗口数和窗口树。报告可能包含会话标题、正文和授权内容，分享前可遮盖敏感值，保留卡片相关节点、字段和缩进。输出目录已加入 `.gitignore`。

### 抓取范围与结果

- Phase 0 通过 `NSRunningApplication.runningApplications(withBundleIdentifier:)` 精确选择主客户端 `com.google.GeminiMacOS`，自动排除 `com.google.GeminiMacOS.FinderSync` 等不同 Bundle ID 的扩展。多个主客户端实例同时运行时报告 PID 并退出。
- 对唯一候选的 `AXWindows` 中每个窗口，按 `AXChildren` 的顺序逐层遍历，覆盖 API 实际暴露的全部后代。每个节点用两空格缩进，记录 `AXRole`、`AXSubrole`、`AXTitle`、`AXDescription`、`AXValue`、`AXIdentifier`。字符串中的换行会转义，便于辨认层级。
- `<no value>` 和 `<unsupported>` 表示属性无值或不受支持。遇到其他读错或子节点环路，报告保留可读数据、标记异常并以状态码 2 退出。没有窗口或未能写出报告时以状态码 1 退出并保留已有文件。正常抓取以状态码 0 退出。
- AX 读取为逐节点快照。窗口内容在遍历期间变化、客户端未暴露部分控件或待确认卡片尚未出现时，报告会受影响。Phase 0 无事件监听，窗口树本身无法证实通知是否触发。

## Phase 1 · 匹配与事件验证

### 实机样本

`probe_output/ax_tree.txt` 于 2026-12-05 17:45:21（北京时间）采集。当时 MCP `Get Me` 的确认卡片正在等待点击。Gemini `1.153.4.1690`，Bundle ID `com.google.GeminiMacOS`，一个窗口、231 个节点、5 处属性读取错误。报告行号仅用于定位此快照。

```text
AXWindow (11)
  AXGroup / AXHostingView (12)
    AXSplitGroup (13)
      AXGroup / AXHostingView (190)        对话区
        AXScrollArea (199)
          AXGroup (200)                   同层有 AXColumn AXIdentifier="content"
            AXRow / AXTableRow (205)
              AXCell (206)
                AXGroup / AXHostingView (207)
                  AXGroup (221)
                    AXGroup (222)         AXDescription="要运行“Get Me”吗？"
                      AXHeading (223)    AXDescription="要运行“Get Me”吗？"
                      AXStaticText (224) AXValue="Allow Gemini to run Get Me on your machine?"
                      AXButton (227)     AXIdentifier="tab_stop_取消"
                      AXButton (228)     AXIdentifier="tab_stop_允许"
                  AXStaticText (229)     AXValue="正在等待输入"
```

允许按钮的 `AXTitle` 为空，`AXDescription` 为 `允许，键盘快捷键为 Command Return`。第 208 行的工具步骤折叠控件是同一消息行中另一个 `AXButton`，其 `AXValue` 为 `已收起`。第 230–231 行是卡片后面的空行。17:25 的主窗口基线曾在历史消息里暴露授权相关标题和按钮；这些历史控件没有本次确认卡片的结构与等待状态证据。

### Phase 2 匹配规则

1. 用主客户端 Bundle ID 限定进程。对话消息列表可通过 `AXScrollArea → AXGroup` 及该组直属的 `AXColumn / AXIdentifier="content"` 识别。
2. 优先检查列表最后一个有消息内容的 `AXRow → AXCell`，跳过尾部空行。要求同一消息内有等待状态 `AXStaticText.AXValue="正在等待输入"`，并有一组包含确认标题、取消按钮和允许按钮的内嵌卡片。只采信卡片内的标题和正文用于内容匹配。
3. 允许按钮须为 `AXButton`。当前中文样本的标识为 `tab_stop_允许`，取消标识为 `tab_stop_取消`。标签匹配使用 `AXDescription` 的按钮文案部分；点击前重新读取当前行、等待状态、按钮启用状态及 `AXPress` 动作可用性。状态无法确认、卡片有歧义或缺少必要字段时跳过。联网提示、其他语言及历史已处理的同形卡片待补样本。
4. `AXWindow.AXTitle` 可读，有 `Gemini` 前缀。启用 `[AUTO]` 隔离前仍需用会话切换和带标记的标题验证此字段。

### 事件验证

**Phase 2 采用 `AXObserver`。** 只读 Swift 监听在实际 Gemini 进程、窗口、对话滚动区和消息列表上的 `AXCreated`、`AXLayoutChanged` 注册成功。进程的 `AXFocusedUIElementChanged`，以及滚动区和列表的 `AXRowCountChanged` 也注册成功。四类通知均有实际回调记录。

- 保留 Get Me 卡片，切出再切回原 Task。监听从初始 1 张待确认卡片，经回调后读到 0 张，再经回调读回 1 张。短时间内连续出现多次布局通知，探针将事件合并后重读消息列表。切回读到的允许按钮仍为 `AXEnabled=true`，动作列表包含 `AXPress`。另一轮取消测试也由回调读到了待确认卡片消失。
- Phase 2 在开关开启时先读取一次当前对话，以覆盖已经挂起的卡片，随后以 `AXLayoutChanged` 驱动消息列表重查，辅以 `AXRowCountChanged` 等事件。合并密集回调，并在活动对话结构变化时重新定位列表。回调只触发重查，许可仍按当前卡片状态判定。
- 已证实回调可在切回对话时发现既有卡片。新卡片在同一对话里首次生成的瞬间落在两次监听之间，此路径留作 Phase 2 的实机验收。当前无降级依据；只有相关事件经实测不可用时，才在 Gemini 正在运行且总开关开启时按至少 1 秒的间隔受控轮询。

## 后续阶段

- **Phase 2 · 菜单栏 MVP**  
  用 AppKit 或 SwiftUI 实现菜单栏常驻图标，灰色表示暂停，绿色表示运行。全局快捷键切换状态。依据 Phase 1 结论实现匹配、`AXPress`、日志和 `Quit`。设置 `LSUIElement = true`，退出时终止应用进程。
- **Phase 3 · 控制与打包**  
  支持 15 分钟、30 分钟或手动关闭。支持可配置按钮文本及卡片内容白名单。若客户端暴露当前对话标题，支持仅匹配标题含 `[AUTO]` 的会话。用 SwiftPM 和 `scripts/build_app.sh` 在终端生成 `.app`。

## 实现约束

- 仅使用原生 Swift、macOS Accessibility API 与 AppKit 或 SwiftUI。禁止 Electron、Python、Node.js、OCR、截屏和坐标点击。
- 优先用 `AXObserver` 监听与 Task 消息列表及卡片变化相关的通知。实测确认所需通知不可用时，才允许在 Gemini 进程运行且总开关开启的条件下以至少 1 秒的间隔轮询。
- 正式应用静默状态的目标为 CPU 接近 0%、内存低于 35 MB。禁止注册 LaunchAgent、LaunchDaemon 或 KeepAlive。退出后进程应从系统进程列表消失。
- 各阶段完成后更新根目录 `CHANGELOG.md`，记录变更、验证和后续步骤。将实测节点、设计决策及限制更新到本文件。

## API 参考

- Apple 文档 [AXIsProcessTrustedWithOptions](https://developer.apple.com/documentation/applicationservices/1459186-axisprocesstrustedwithoptions)。
- Apple 文档 [AXUIElementCopyAttributeValue](https://developer.apple.com/documentation/applicationservices/1462085-axuielementcopyattributevalue)。
- Apple 文档 [NSRunningApplication 的 Bundle ID 查询](https://developer.apple.com/documentation/appkit/nsrunningapplication/runningapplications%28withbundleidentifier%3A%29)。
- Apple 文档 [AXObserverAddNotification](https://developer.apple.com/documentation/applicationservices/1462089-axobserveraddnotification) 和 [AXObserverGetRunLoopSource](https://developer.apple.com/documentation/applicationservices/1459139-axobservergetrunloopsource)。
