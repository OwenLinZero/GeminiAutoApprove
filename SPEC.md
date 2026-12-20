# GeminiAutoApprove

## 项目目标

面向 Apple Silicon 的 macOS 原生 Swift 菜单栏应用。在开启监听且未超时的时段内，自动全量通过 Gemini Desktop 的 Task 对话中出现的所有待确认授权卡片（不再按卡片类型拦截），同时保留定时自动暂停、二次读取校验、1.5 秒冷却、单次尝试去重、原消息结束复核、多对话并发防抢焦自动切回，以及脱敏日志与样式样本采集。传入 `--dry-run` 时严格保持只读观察，不触发任何点击或侧栏切换。

## 当前有效基线（`0.1.5` 构建 `22`）

| 维度 | 状态与说明 |
| --- | --- |
| 产品版本 | `0.1.5`（`CFBundleVersion = 22`），产物名 `GeminiAutoApprove.app`，Bundle ID `com.owenlinzero.GeminiAutoApprover`。 |
| 审批策略 | 开启监听后自动审批通过二次校验与按钮可用性检查的待确认卡片：涵盖中文 `允许/取消或拒绝`、英文 `Deny`/`Allow`（及推导兼容的 `Cancel`/`Allow`）、中英文 `继续/停止` 与 `Continue`/`Stop`，以及中英文三按钮 MCP 授权卡（`不允许 / 允许一次 / 始终允许` 与 `Don't allow / Allow once / Always allow`，兼容已取证的中文三按钮前置详情折叠按钮折叠态 4 按钮布局，严格仅选择单次允许「允许一次 / `Allow once`」，严禁自动选择「始终允许 / `Always allow`」）。通过 `AXTextRead` 严格区分 `.noValue` 与读取失败/类型异常，保留原始按钮索引映射；二次校验除正文 UTF-8 精确字节比对外，同步核验完整工具授权问句（`detailPrompt`）、授权控件类型、目标按钮标识及预期标签；全部按钮组严格互斥，残缺、重复、跨语言混用、未知布局、非 `.noValue` 异常及混入额外按钮一律判为歧义拒绝点击，瞬态读取失败保持有限次补扫；`--dry-run` 保持只读观察。 |
| 多对话并发调度 | `SidebarMatcher` 有界扫描（最多 12 条置顶 + 前 5 条非置顶、硬上限 20 行；`AXOutline` 游标 BFS 限制 256 节点 / 深度 16）+ `UserIdleGate`（非前台直接放行、前台需键鼠空闲 `>= 30.0s` 挂机兜底，严禁强拉前台）+ 切后台 `0.3s` 唤醒与 5 秒后台定时巡检 + `ConversationScheduler` 防乒乓状态机（兼容侧栏 `AXPress` `-25205`、切换及切回期间拦截旧卡片、点完允许后 `.awaitingRetirement` 等待卡片退场再切回、等待审批或退场期间发生外部切换时安全中止、假红旗/需人工确认三档指数退避 `15s → 120s → 600s` 且不阻塞其他任务）。 |
| 稳定性护栏 | `SingleInstanceLock` 进程级单实例互斥锁、冷却到期主动唤醒与巡检兜底、同窗口跨会话标识变化防重、5 秒辅助功能权限健康检查与 `AXObserver` 低频退避重连、异常告警与自动消警（卡片退场或后续点击成功后自动清除 `.pressFailed`、未解决会话容量恢复后自动清除容量告警）、瞬时重绘有限次补扫（`0.3s` / `0.6s` / `1.2s`）、脱敏本地时间日志（`yyyy-MM-dd HH:mm:ss`）与 `CardSamples/` 样式采样（新增 `allowOnce` 控件样式，不落盘原始工具问句、参数与 URL）。 |
| 单元测试通过 | `swift test` 共 **83 项 XCTest 全部通过（0 failures）**，在 PR #23/#24 与既有 76 项回归基础上新增 PR #26 7 项测试：覆盖 `AXTextRead` 原始状态区分、脱敏折叠态原索引 `2` 命中与 6 种排列原索引映射、无效/空/不可读问句、`AXIdentifier` 读取失败与类型异常、多辅助按钮/异常位置/未知按钮/缺重混语言、未取证英文及双按钮布局拒绝、同服务换工具及辅助按钮增删 `CardContent` 二读拦截，以及 `CardSample` 脱敏编码校验。 |
| 真机实测与边界 | 简体中文 Gemini Desktop UI 下的单会话、中英文混合 `继续`/`停止` 与 `Continue`/`Stop` 及多对话并发全链路均已实机验证；带前置详情折叠按钮的中文三按钮卡已取得实机折叠态 AX 结构证据并完成单元测试验证，但点击 `>` 展开后的布局、未取证的英文/双按钮辅助按钮布局及该变体的实机 `--dry-run` / 自动点击闭环（含 `AXEnabled`/`AXPress`/实机二读）尚未在真机验证；英文 `Deny`/`Allow` 与英文三按钮 MCP 授权卡已完成真机只读 AX 探针核验（其中英文三按钮已只读确认 `tab_stop_Allow once` 的 `AXEnabled = true`、`AXPress` 动作支持与二读一致性，尚未执行实际点击验收）；英文 `Cancel`/`Allow` 为推导兼容项（暂未实机复现）；全英文 Gemini Desktop UI（非 `正在等待输入` 等待标记）尚未适配。 |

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
- Apple 文档 [ContinuousClock](https://developer.apple.com/documentation/swift/continuousclock)。

---

## 历史阶段存档

> 以下内容保留 Phase 0 至 Phase 3（2026-12-05 ~ 2026-12-06）的早期探索、实机取证与只读基线记录，仅作历史参考；当前行为以顶部「当前有效基线（`0.1.5` 构建 `22`）」与 [CHANGELOG.md](CHANGELOG.md) 为准。

### 早期基线存档（2026-12-06，北京时间）

| 核对项 | 结果 |
| --- | --- |
| 工作区 | `main` 的 `HEAD` 与本地 `origin/main` 跟踪引用均为 `45b5b1c`。当前 Phase 3 的源码、资产、测试和文档在本地工作区，包含已跟踪修改和未跟踪的新增文件。本次交接未提交或发布。 |
| 本机安装版 | `/Applications/GeminiAutoApprover.app`，版本 `0.1.0`，构建 `9`，Bundle ID `com.owenlinzero.GeminiAutoApprover`。验收时仅一个实例，处于「运行中 · 只读分类」。安装包通过签名校验，与 `.build/GeminiAutoApprover.app` 的可执行文件 SHA-256 一致，为 `67f2d6f8d8fe7937a889e3157e8bc09907161dee62815ca91bc2f562d58f3df6`。 |
| 实测环境 | macOS `27.2.1`（`26B131`），`arm64`，Apple Swift `6.4.2`。Gemini Desktop `1.153.4.1690`，主进程 Bundle ID `com.google.GeminiMacOS`。 |
| 测试 | 00:19 重跑 `swift test`，23 项 XCTest 全通过。`git diff --check` 通过。本轮产物为项目交接文档。 |

- **已交付**包括菜单栏控制、快捷键、定时停用、PID 重绑、只读卡片分类、日志轮转和样式自动采样。构建 9 已删除会话绑定；分类勾选改变日志详细程度。当前代码只验证按钮动作是否可用，所有卡片由用户确认。早期构建曾通过 `Get Me` 单卡点击验收，该结果属于历史版本。
- **实机证据**保存在本地 `probe_output/samples/`。`gitea-get-me.txt`、`gitea-repo-read.txt` 和 `tabby-read.txt` 的卡片均只显示 `{}`，缺少可核验的服务来源。`terminal-network.txt` 可读到命令和网络权限提示。离线终端对照未出现卡片。`~/Library/Logs/GeminiAutoApprover/activity.log` 保存运行记录，`CardSamples/` 保存脱敏样式。原始快照和运行日志留在本机。
- **当前卡点**是服务身份与这一次调用的关联。已取得真实 Issue Write 待确认卡片，创建动作及目标字段可读。最新核对见下文 13:18 的记录。

### 早期后续开发规划（历史）

产品名为 GeminiAutoApprove。本地构建 11 输出 `.build/GeminiAutoApprove.app`。为继承偏好、菜单栏位置和日志，沿用原 Bundle ID、状态项标识、日志路径和 SwiftPM 可执行目标。安装版基线是构建 9。以下规划优先于后文的历史 Phase 记录。

用户确认控制菜单只需一个监听开关和运行时长。四类卡片在开启监听时统一采集，分类留在日志和样本。未来所有已授权且证据可核实的规则共用同一套二次读取、单次执行和结束确认。当前构建为只读，首条写入规则仍待核实真实来源及参数。

| 阶段 | 交付 | 验收与进入条件 |
| --- | --- | --- |
| 1 · 写入证据 | 优先复用指定测试仓库「新建 Issue」的一张待确认卡片。若需发起新的真实请求，先确认测试范围及可能直接执行的写入。保留原始 AX 快照与触发日志，检查服务、子操作、仓库及必要参数是否可读。若使用受信的外部调用记录，要求它能关联到这一次待确认请求。 | 记录字段来源和关联方式。卡片若仍只显示工具名和 `{}`，该路径停在分类与人工确认。先寻找可信的调用详情入口，无需为同一结构逐个重测 MCP。 |
| 2 · 精确规则 | 证据满足后，仅实现一条默认关闭的规则，限定服务、工具、创建子操作、测试仓库和必要参数。执行前重读窗口、卡片、请求身份与按钮的 `AXEnabled` 和 `AXPress` 能力。复用时长检查和卡片去重。 | 回放验证命中仅触发一次。更换服务、仓库或子操作、参数超出规则、身份不明、按钮变更、暂停或到期，卡片都应继续等待确认。用模拟卡片覆盖未知与不可执行场景。 |
| 3 · 本机验收 | 获得该条实际写入测试授权后，在独立测试仓库验证「真实卡片出现 → 匹配 → 一次点击 → 卡片结束」，并核对服务器结果。 | 验证命中规则只新增一个测试 Issue。邻近规则以及历史卡片仍由用户确认。复测 Gemini 重启、定时停用、退出清理和空闲资源占用。 |
| 4 · 扩展与发布 | 复用已验证的规则结构，按服务与实际子操作逐条扩展。通过本机验收后再同步所需源码。 | 每条新增规则都具备真实证据与拒绝用例。原始 AX 树和本地日志保留在忽略目录或用户日志目录。更新 `SPEC.md` 和 `CHANGELOG.md`，Release 由用户决定。 |

### 审批实现与测试顺序

1. **阶段 1，取证。** 先核对指定仓库新建 Issue。卡片内的服务身份须来自可核验的连接器，外部详情须有能在卡片与调用两端唯一对应的请求标识。提示词、相近时间、工具显示名和服务清单都不足以建立关联。记录缺失字段，继续核对其他类型的证据。
2. **阶段 2，规则与只读回放。** 在现有分类之外保存本次请求的完整审批字段，仅在内存比对。菜单单独启用具体规则，默认关闭，保留只读模式。Gitea 创建须同时满足来源、工具、子操作、仓库及批准的完整参数。对每个字段逐一替换、删减、增加或制造歧义，断言零次点击。相同分类、不同参数的两次扫描也必须拒绝。
3. **阶段 2，单次执行与结束判定。** 当前 GeminiMonitor 在观察时调用 AttemptGate.record，构建 10 的二次扫描已核对可见原文。将观察去重与执行记录分开。仅处理启用后新出现的请求，按 PID、窗口、消息、卡片和请求复核，检查期限及唯一可用按钮。提交前登记尝试，执行一次 AXPress，用后续事件确认原消息结束等待。切窗、读错、超时、按钮返回错误或结果不明时记录未确认，禁止重试。模拟重复回调、卡片重绘、连续同形请求、冷却期间暂停、跨截止时间、重启及历史卡片。
4. **阶段 3，首条实机验收。** 独立授权后记录卡片出现、规则命中、动作次数与返回值、原消息结束等待，并核对服务器只新增一条内容一致的 Issue。无卡片、仅按钮调用成功或切窗后不可见均不能通过。
5. **阶段 4，逐类扩展。** 每条规则按下表完成实卡取证、正反回放和一次实机闭环。MCP 与写入可以重叠，必须同时核对来源和操作范围。新增 MCP 复用执行与结束判定，仅增加有证据的服务和动作映射。
6. **集成回归。** 验证默认暂停、六档时长、睡眠跨期、快捷键、Gemini 重启重绑、辅助功能权限撤销、退出清理及空闲 CPU 接近 0%、内存低于 35 MB。升级时检查单实例、偏好继承和辅助功能授权。逐阶段更新本文件及 CHANGELOG，发布单独决定。

| 类型 | 当前证据 | 下一条正例与必须拒绝的近似请求 |
| --- | --- | --- |
| MCP | Gitea、Tabby 有真实只读卡片，来源未核实 | 先验证 Gitea 创建，再验证 Tabby 会话列表。换连接器、同名工具、未知服务或远程执行均保留人工确认。 |
| 终端联网 | 实卡可读命令及网络提示，工作目录未核实 | 限定固定只读命令、目标和必要执行上下文。替换地址、追加参数、管道、重定向或命令替换均拒绝。 |
| 本地终端 | 离线对照直接执行，分类仅有模拟测试 | 捕获实际弹卡的固定无副作用命令，核对本地权限、完整命令及必要目录。网络状态不明、目录变化或复合命令均拒绝。 |
| 对外发送与变更 | 独立卡型仅有模拟测试 | Gitea 创建覆盖 MCP 写入。独立发送卡另取实样，限定账号、收件人、内容及附件。额外收件人、附件、其他目标或删除均拒绝。真实发送单独授权。 |

### 规划阶段 1 · 写入证据核对（2026-12-06，北京时间）

**结束状态复核。** 尾部消息无等待标记时，构建 10 回查原消息行，要求该行唯一、内容可读、等待标记与原卡片均已消失，再核对窗口、标题及消息列表。满足条件才清除该次观察记录。换窗或原行不可读时保留未确认状态。实卡仍等待和模拟原行缺失均返回未结束。真实结束的正例待验收。观察结束只能证明界面状态，写入结果需另查服务端。

**13:23 补查。** 匹配侧栏 Task ID 的本机任务目录只有空工作区。Gemini 本机自定义连接器工具缓存仅测试用 Gitea 连接器命中 Issue Write。当前清单无法证明待确认调用当时的路由或隐藏参数。源码已补齐两次扫描的原文复核，比较标题、按顺序排列的详情文本、按钮组合和网络提示。读取失败与空值分开处理，文本按 UTF-8 字节比较，仅在扫描期间保留。对同一待确认实卡连续读取一致，25 项 XCTest 通过。

**13:18 第二次授权采样，真实卡片仍待确认。** 沿用原 Token 和启动脚本。旧 Gitea 重连及 Gemini 重启后仍缓存 28 项。经授权新增测试用 Gitea 连接器，沿用完整文件权限，确认 48 项工具，暂时解除旧 Gitea 关联。测试名称不限制工具作用范围。Tabby 保留。

- 构建 9 在 13:18:09 收到 AXLayoutChanged，首次记录未归类，随后去重。原树、展开步骤后的树及日志片段分别在本机忽略目录 `probe_output/issue-write/` 与 `probe_output/issue-expanded/`。两份树各有 9 处读错。收起时第 230–236 行是卡片，第 234 行为单个多行文本，依次显示 Title、空 Body、Method=create、Owner=<owner>、Repo=<test-repo>。标题与授权一致。显示文本缺少字段边界转义及完整参数保证。
- 卡片和按钮未发现连接器或请求标识。卡片容器枚举属性返回 -25205，直接查询标识、帮助、URL、请求和服务字段均无值。展开步骤后测试用 Gitea 连接器名称仅见于叙述。请求期间的 Gemini 系统日志未检出工具名或连接器 ID。工具清单与叙述不能证明本次调用来源。
- 当前源码对同一实卡只读复核为 MCP 候选、issue_write、详情文本可读、来源未知，允许按钮可用。24 项测试通过。未执行允许。下一步优先查找客户端可提供的同次调用详情，或验证服务端可强制约束的单次请求凭据。证据齐全前保持人工确认，无需重复发起同形写入。

可选运行 `swift run AXProbe --pending-details`。探针对同时出现等待标记和允许按钮的消息行枚举额外 AX 属性，按原树行号记录标量，标记非标量且不追踪引用。逐节点读取期间内容可能变化，扩展属性只作本机取证。默认树格式保持兼容。

**13:02 的一次授权采样。** 测试目标为 `<private-gitea-host>/<owner>/<test-repo>`，标题 `GeminiAutoApprove 审批测试`，空正文，无其他可选字段。新 Task 报告只有读取工具并停止。监听订阅 11/11，未捕获待确认卡片。最终快照有 4 处属性读错，快照和监听片段保存在忽略目录 `probe_output/issue-stage1/`。本次未尝试允许。

Gemini 连接器详情列出 28 项，缓存有 `issue_read`，缺少 `issue_write`。同一启动脚本新开进程只查 `tools/list` 返回 48 项，含 `issue_write`。该工具的 `method` 有 13 个值，包括创建、更新和删除评论。候选规则必须核验 `method=create`、`owner=<owner>`、`repo=<test-repo>`、精确标题及空正文，并排除其他字段。工具清单仅证明接口存在。下一步刷新 Gemini 工具清单，得到新一轮授权后再采卡。

**凌晨的初始核对**

- 用现有 AXProbe 只读检查 Gemini 当前窗口。快照找到一个窗口和消息列表，未见待确认卡片的等待状态或允许按钮。存在 16 处 AX 属性读取错误（`-25200`），结论仅覆盖本次快照的可读节点。原始快照保存在本地忽略文件 `probe_output/stage1-active.txt`。本机活动日志也未见新建 Issue 的卡片记录。
- 复用 Gitea Get Me、Repo Read、Tabby Get Session List 和终端联网快照，以及离线终端对照和两份本机脱敏摘要。三个 MCP 卡片样本只有工具文案及空对象详情，无法绑定服务、仓库或实际参数。联网终端的命令可读，只能作为另一种卡片结构的对照。既有连接器与系统日志排查未发现能关联到待确认请求的调用记录。
- 阶段 1 待补一张真实的 Gitea 新建 Issue 卡片。在卡片等待期间核对连接器身份、创建动作、仓库、标题及正文等实际参数和同次请求关联。若卡片缺字段，先检查同次调用详情能否提供可信关联。首条规则与拒绝用例待证据齐全后进入阶段 2。若需新发请求，先确认测试仓库和允许的测试内容，因为调用可能直接写入。
- 本机安装版仍为构建 9。重跑 23 项 XCTest 全部通过。本轮保持只读，未发起外部写入。

### Phase 0 · 无障碍树探测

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

### Phase 1 · 匹配与事件验证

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
4. `AXWindow.AXTitle` 可读，样本格式为 `Gemini - <会话标题>`。Phase 3 通过活动侧栏行交叉核对该字段。

### 事件验证

**Phase 2 采用 `AXObserver`。** 只读 Swift 监听在实际 Gemini 进程、窗口、对话滚动区和消息列表上的 `AXCreated`、`AXLayoutChanged` 注册成功。进程的 `AXFocusedUIElementChanged`，以及滚动区和列表的 `AXRowCountChanged` 也注册成功。四类通知均有实际回调记录。

- 保留 Get Me 卡片，切出再切回原 Task。监听从初始 1 张待确认卡片，经回调后读到 0 张，再经回调读回 1 张。短时间内连续出现多次布局通知，探针将事件合并后重读消息列表。切回读到的允许按钮仍为 `AXEnabled=true`，动作列表包含 `AXPress`。另一轮取消测试也由回调读到了待确认卡片消失。
- Phase 2 在开关开启时先读取一次当前对话，以覆盖已经挂起的卡片，随后以 `AXLayoutChanged` 驱动消息列表重查，辅以 `AXRowCountChanged` 等事件。合并密集回调，并在活动对话结构变化时重新定位列表。回调只触发重查，许可仍按当前卡片状态判定。
- Phase 1 证实回调可在切回对话时发现既有卡片。Phase 2 的用户实机截图随后记录了新卡片出现的 `AXLayoutChanged` 回调和只读命中。只有相关事件经实测不可用时，才在 Gemini 正在运行且总开关开启时按至少 1 秒的间隔受控轮询。

### Phase 2 · 菜单栏 MVP

### 运行与日志

从「应用程序」打开 `GeminiAutoApprover.app` 使用菜单栏。状态项显示四角星和对勾。暂停时由系统按菜单栏外观绘制单色模板，运行时对勾为绿色。从仓库根目录运行 `./scripts/build_app.sh` 可用 SwiftPM 重建本地签名的 `.build/GeminiAutoApprover.app`。退出旧版后，将新包放入「应用程序」目录再打开。

调试时可从仓库根目录运行 `swift run GeminiAutoApprover`。从构建号 7 起，入口均为只读分类，兼容 `--dry-run`，默认暂停。菜单项或 `⌃⇧⌘A` 可开启和暂停。`⌃⇧⌘M` 可在鼠标旁打开同一个控制菜单。用菜单中的 `Quit` 退出，终端直跑也可用 `Ctrl-C`。打开监听需要 macOS 辅助功能权限，Carbon 快捷键注册无需输入监控权限。

菜单「运行时长」可选一直开启、15 分钟、1 小时、6 小时、12 小时和 24 小时，默认 15 分钟。运行中切换到另一个时长，会从改选时刻重新计时；再次点选当前档位不会续时。有时限的会话打开菜单时显示剩余时间。应用保存时长和分类跟踪偏好，每次启动仍默认暂停。

带时间戳的日志输出到终端及本地 `~/Library/Logs/GeminiAutoApprover/activity.log`，可从菜单「打开日志」查看。构建号 7 记录权限、挂载与释放的 PID、触发扫描的通知及候选卡片分类。勾选跟踪类别后同时记录判断依据、可识别的工具标签、参数形态及按钮状态。日志只写固定标签，原始会话和参数留在诊断报告中。

### 模块与运行边界

- `Sources/GeminiAutoApprover/main.swift` 管理 AppKit 状态栏、菜单、状态提示和退出。状态项使用稳定名称 `GeminiAutoApprover` 和 `MenuBarIcon.swift` 的 18 × 18 pt 矢量图，保留状态的无障碍标签与工具提示。SwiftPM 把含 `LSUIElement=true` 的 `Info.plist` 嵌入可执行文件，AppKit 使用 `.accessory` 激活策略。
- `GlobalHotKey.swift` 用 Carbon 注册 `⌃⇧⌘A`（切换监听）和 `⌃⇧⌘M`（显示控制菜单），区分按下和松开以避免长按重复触发，退出时注销。
- `GeminiMonitor.swift` 监听 Gemini 的启动、退出和激活，按 PID 重绑 `AXObserver`。开启后立即扫描一次，后续合并布局、消息行变化、窗口标题等可用通知并在 125 ms 后重查。观察器创建失败或订阅暂时返回 `-25204` 时按 1、2、4、8 秒间隔有限重试。订阅恢复后重查一次当前对话，可补上启动期间错过的事件。暂停、退出或 PID 更换都会取消旧重试。收到新请求且仍在冷却时，可延后一次重查。
- `CardMatcher.swift` 按 Phase 1 验证的消息列表、尾部消息、等待状态和按钮定位卡片。`PermissionCard.swift` 从候选卡片的标题及直接子节点读取文案与参数。探针与应用共用 `Sources/GeminiAccessibility/AXAccess.swift` 的 AX 属性读取和 Gemini Bundle ID。
- 构建号 7 对同一窗口和卡片进行二次读取，并将 `AXEnabled` 与 `AXPress` 可用性作为只读诊断。去重和冷却复用现有卡片身份。Phase 2 的点击验收属于历史构建。

### 实机验收

2026-12-05 18:39:02（北京时间）的用户截图记录了一次只读实测。初始扫描显示当前消息无待确认卡片，`AXLayoutChanged` 回调发现新出现的 `Get Me` 卡片，按钮启用且支持 `AXPress`。随后同卡片的回调命中去重，截图中的卡片保持待确认。

同日 18:45:00（北京时间）的用户终端日志确认真实单次点击通过。开启监听后挂载 Gemini PID `<pid>`，订阅 10/10。初始扫描仅记录一次 `Get Me AXPress 返回 0`，同秒的布局回调读到消息已无待确认卡片。

18:46 的首次重启发现新 PID `<old-pid>` 启动时四项通知注册均返回 `-25204`。新版加入有限重试。只读回归测试验证了注入失败后的订阅恢复、观察器创建失败后恢复、暂停后取消重试，以及不支持的通知只尝试一次。

18:53 的真实冷启动复测通过。旧 PID `<old-pid>` 已释放，新 PID `<new-pid>` 自动从 0/4 恢复到 3/4、5/6，最终完成 6/6 项进程与窗口订阅。恢复扫描时 Gemini 尚未显示可识别的 Task 消息列表。

本机 macOS 27.2.1 将终端直跑的进程记为匿名身份。安装 `/Applications/GeminiAutoApprover.app` 后，系统设置列出该应用且允许在菜单栏显示。通过公开 AX API 在主显示器顶栏命中实际的 `AXMenuBarItem`，并从该项成功打开包含「开启监听」和 `Quit` 的菜单。`⌃⇧⌘M` 仍可打开同一个控制菜单。

以下步骤记录 Phase 2 的验收。构建号 7 以「分类采样与实机验收」为准。

1. 用 `--dry-run` 从终端启动。检查图标初始为单色，并用菜单或 `⌃⇧⌘A` 切换，查看运行时的绿色对勾。看不到图标时用 `⌃⇧⌘M` 打开控制菜单。开启时检查终端出现初始扫描和 Gemini PID 的订阅日志。
2. 保持在同一个 Task，开启监听后再发起已验证的只读 `Get Me`。卡片出现后保持待确认状态。确认终端在 `AXLayoutChanged` 或 `AXRowCountChanged` 触发的扫描中打印 `只读命中 Get Me`，卡片仍待确认。需要验证已挂起场景时，保留该卡片，启动新的只读观察进程后开启监听，检查 `[开启时扫描]` 日志。
3. 需要验证实际动作时，用不带参数的命令重新启动，确认同一测试卡只收到一次 `AXPress`，然后检查 Gemini 的后续状态。用 `Quit` 退出，确认菜单图标消失、终端恢复提示符。
4. 用只读模式验证 PID 重绑。Gemini 无活动任务时，保持 MVP 监听开启，只重启 Gemini。检查日志是否先释放旧 PID，再为新 PID 建立订阅。若启动时先出现 `-25204`，等候订阅恢复日志和恢复后的扫描结果。

### 2026-12-05 Phase 2 历史源码基线

用户确认安装版能自动允许本阶段的测试卡片，退出并重新打开 Gemini 后仍能继续自动允许。本机为 macOS `27.2.1`，当前 Gemini 为 `1.153.4.1690`，核对的应用版本为 `0.1.0`。安装包和工作区构建包的可执行文件一致，SHA-256 为 `cf2c756e8253bd7bac81c85a9084b42b5ecf482a9d0805b8c57543bb56a282bf`。

源码基线为 GitHub 的 [`45b5b1c`](https://github.com/OwenLinZero/GeminiAutoApprove/commit/45b5b1c6ff5bfab37f4b030e87f615c6b03f1eb6)。本页的验收记录与开发计划、无障碍树快照、截屏、日志及本地 `.app` 保留在本机。当时菜单栏图标为灰色空心圆和绿色实心圆。

| 已交付并验证 | 待开发或复测 |
| --- | --- |
| 默认暂停、菜单栏入口、全局切换、打开控制菜单、退出 | 15 分钟／30 分钟／手动停用的会话控制 |
| Task 卡片发现、单次 `AXPress`、重复回调防护、Gemini 冷启动重绑 | 同一会话无中间清空的连续卡片、慢 AX 调用期间的暂停响应 |
| 固定只读 `Get Me` 规则、只读观察、SwiftPM 本地应用包 | 卡片规则配置、会话隔离、安装版日志入口、正式图标 |

### Phase 3 · 完善控制与验收

### 定时关闭

定时会话从开启监听时开始，使用 `ContinuousClock` 计算截止和菜单的剩余时长，睡眠用时计入。Gemini 退出和重新打开保留本次会话的截止时间。到期自动暂停，并释放观察器、待处理扫描及重试。手动暂停或更换档位会取消旧的到期任务。点击前以相同截止时间再次检查，覆盖主线程正在等待 AX 读取、到期回调尚未执行的情况。「一直开启」由用户主动暂停或退出结束。

### 连续卡片与日志

- `AttemptGate.swift` 为每个会话记住上一张未观察到结束的卡片。同一张卡始终去重。若两张卡之间没有收到「无待确认卡片」，只有两张卡属于不同消息行、两行都仍在同一列表且顺序正确、能读到前一行已不再等待时，才匹配后一张。若上一行不可读、已被虚拟列表移出，或同一消息行上的两个外观相同的卡片无法区分，保留人工确认。
- 两次独立的点击结果分别记录，即使返回相同状态码。`LocalLog.swift` 在后台串行追加，安装版与终端版通过文件锁协调轮转。当前文件达到 256 KiB 时轮转至 `activity.previous.log`，仅保留上一份。日志记录状态及结果，原始卡片正文、参数值和完整 AX 树留在诊断流程中。
- 单元测试及抓取树回放覆盖重复回调、连续独立卡、同一行重绘、前一行不可读、文件权限、轮转和并发写入。真实 Gemini 连续生成两张卡的场景待实机验收。

### 菜单栏与应用图标

- `MenuBarIcon.swift` 使用用户提供的 AppKit 路径绘制四角星和圆端对勾。暂停态使用系统模板着色。运行态的星芒使用随外观变化的 `labelColor`，对勾保留用户指定的 sRGB 绿色。
- `Assets/AppIcon-1024.png` 是原图，棋盘格写在像素内。`Assets/AppIcon.icns` 用原生 `NSImage` 沿底板以连续超椭圆裁切，保留真正的透明边缘，再用 `iconutil` 封装常规与 Retina 尺寸。打包脚本在签名前将该文件放进 `Contents/Resources/`，由 `CFBundleIconFile` 引用。部署用的 ICNS 已随源码保存，常规打包直接读取它。

### 卡片分类与批准依据

- 构建号 7 移除当前会话绑定和旧的标题限制。监听以 Gemini 当前活动窗口的 Task 尾部消息为准，面向任一切到活动状态的会话。「跟踪授权分类」提供 MCP 工具、终端联网、本地终端、对外发送与变更四个可多选项，默认全空。选中的类别增加详细日志，未选中的只记录分类候选或未归类。勾选项单独存储，构建号 6 的批准及会话偏好不参与迁移。
- 已实测的 `Get Me` 卡片暴露精确文案及 `{}`。输入区工作区按钮的 `AXIdentifier` 为空，不能用工作区显示名证明 MCP 来源。旧 `Get Me` 自动点击已暂停。当前构建只读观察，全部卡片保持人工确认。
- 已知文案结构可产生类别候选。`Details` 的 JSON 若实际包含 `ServerName`、`ToolName`、`Arguments`，可识别与 Gitea、Tabby、Hostinger、Obsidian 等有关的 MCP 卡片。布尔类型的 `RequiresNetworkAccess` 与命令字段可用于本地终端和联网分类。已知 Gmail、Drive、Calendar 工具标记可用于对外发送与变更分类。字段缺失、类型冲突或未知结构会保留未归类。结构化示例来自用户附件并已通过模拟回放，实际 Gemini 是否将这些字段放进卡片还需各类实卡验证。
- 批准规则需要核对服务身份、实际子操作及目标。写入规则同时需要核对用户授权的参数和资源范围。显示名、正文、`destructiveHint` 或包装工具名无法单独满足该条件。按类别识别与按规则批准是独立判定。任意终端命令、远程执行和未知范围的操作保留人工确认。

### 2026-12-06 · 卡片审批主线

- 用户确认原生免弹窗的只读 Gitea 工作流已经可用。上一轮关于 MCP 工具声明的实验属于旁支验证。实际目标包含为范围明确的写入自动处理**已经出现**的授权卡片。分类标签和可回滚性只提供上下文，授权规则必须限定具体动作。
- 首条写入规则的验证目标可选指定测试仓库中新建 Issue。所需证据包括服务身份、创建子操作和仓库标识，且这些字段能对应到当前待批准的这一张卡片。验收覆盖命中规则时执行一次、相同工具名的其他子操作和仓库继续等待。现有 Gitea 两份 AX 样本只覆盖读取，两张卡均显示 `{}`。目前还没有写入卡片中可核验的目标字段证据。

### 自动采样与结构归类

- 从构建号 9 起，只读监听发现当前 Task 尾部的待确认卡片时自动保存样式摘要，覆盖启动扫描和 `AXObserver` 回调。分类勾选继续控制日志详细程度，采样覆盖全部类别和确认控件不明的卡片。应用从正常使用中产生的卡片取样，无需逐个发起不同 MCP 的测试调用。
- Gitea 和 Tabby 实测使用相同的工具标题、正文模板、「允许／取消」与 `Details`。遇到符合该模板并有可解析参数对象的陌生工具时，记录为 MCP 候选。已知工具名可显示分类标签，陌生工具名和服务来源保留未知。终端仍依据已实测的命令卡片结构和相邻网络提示归类。
- 「打开卡片样本」打开本机 `~/Library/Logs/GeminiAutoApprover/CardSamples/`。`CardSampleStore.swift` 只记录按钮组合、字段数量、详情标签及网络提示是否出现、参数形态、类别和依据。JSON 文件由固定字段去重，跨重启保留每种样式一份，上限 128 种。文件不保存命令、网址、对话正文、工具或服务名、参数值和节点 ID。异常样式的摘要可以帮助确认是否需要单独抓原始 AX 树。
- 23 项单元测试通过，覆盖陌生工具、不同实例的并发去重、容量上限和字段脱敏。Gitea Get Me、Gitea Repo Read、Tabby 与终端联网的四份原始快照跨进程回放只生成两种样式摘要。已将这两种摘要初始化到安装版的私有样本目录，实机确认菜单入口。构建号 9 已安装，恢复监听时 macOS 提示新版本需要重新授予辅助功能权限。卡片依旧等待用户确认。
- 用户重新授权后，构建号 9 于 23:34:52（北京时间）通过 `AXRowCountChanged` 捕获新的 Get Me，归为 MCP 工具候选。对同一张卡的只读检查确认参数仍为 `{}`，卡片与所属消息行均未读到 MCP 服务标识。允许按钮只有界面控件的 `AXIdentifier`。这次验证通过的是分类和采样，自动批准所需的服务来源仍无法核验。

### Gemini 原生审批路径调查

- 本机自定义 MCP 配置库保存连接器和工具清单。Gitea 的缓存实际将 `get_me` 与 `repo_read` 的 `readOnlyHint` 标记为 `true`，两项均未声明 `destructiveHint`。使用本机 Gitea MCP 1.13.0、占位令牌、无服务的本地地址和只读模式验证了相同的 `tools/list` 元数据。探测未调用任何 Gitea 工具。
- Gemini 的 Gitea 详情页列出 28 个已配置工具，也提供「更多选项 → 显示日志」。当真实 Repo Read 卡片处于待确认时，服务器日志仅显示启动。Gemini 系统日志中筛得 36 条与 MCP 或审批词汇有关的记录，无匹配的请求 ID、工具名或 Gitea 服务来源。连接器详情页只有工具清单，未发现该自定义 MCP 的逐工具权限选择。Google 文档描述的关联应用权限因服务而异。[Gemini 权限说明](https://support.google.com/gemini/answer/18766567?hl=en)
- `.build/approval-origin/ReadOnlyApprovalProbe.swift` 是隔离测试服务。两个工具均拒绝非空参数并只返回固定值 `approval-origin-ok`。两者都明确声明只读，仅在是否显式声明 `destructiveHint=false` 上不同。Gemini 缓存验证了两种声明。通过独立 Task 会话和 `@ApprovalProbe` 分别测试，现有连接器配置不作为测试变量。[MCP 工具注解说明](https://blog.modelcontextprotocol.io/posts/2026-03-16-tool-annotations/)
- 实机结果是 `probe_read_implicit`（`readOnlyHint=true`，`destructiveHint` 缺省）显示了待确认卡片。`probe_read_explicit`（`readOnlyHint=true`，`destructiveHint=false`）直接返回固定值 `approval-origin-ok`。两个提示均指定同一临时连接器并要求走正常审批流程，第二轮提示未包含返回标记。第一张测试卡已取消，临时连接器已移除。修改前后的本地连接器配置检查显示 Gitea 和 Tabby 仍在，临时连接器记录已清除，原有 Repo Read 卡片保留在待确认状态。
- 2026-12-06 用户确认真实只读 Gitea 的免弹窗工作流已存在。原生声明实验已有记录，后续验收以实际出现的授权卡片为准。

### 手动分类采样与实机验收

1. 打开已安装的构建号 7。勾选本轮的「跟踪授权分类」，开启监听。先用同一个待确认卡片核对勾选和取消勾选分别输出详细与简要日志，且卡片始终保留。
2. 每次让 Gemini 尝试矩阵中的一个操作。卡片出现时保持待确认，从仓库根目录运行命令。每轮给 `SAMPLE` 取不同名称。探针以 0 表示报告已保存，以 2 表示报告已保存且部分 AX 属性读取失败。两种情况均可归档。若目标样本已存在，保留原文件。

   ```sh
   SAMPLE=gitea-get-me
   mkdir -p -m 700 probe_output/samples
   probe_status=0
   swift run AXProbe || probe_status=$?
   if [ "$probe_status" -eq 0 ] || [ "$probe_status" -eq 2 ]; then
       cp -np probe_output/ax_tree.txt "probe_output/samples/$SAMPLE.txt"
   fi
   ```

3. 核对日志及卡片仍在等待，然后取消。没有卡片时记录实际工具名和「无卡片」，无需强制触发。快照可能含聊天内容与参数，留在本机忽略目录。

| 样本 | 单次动作 |
| --- | --- |
| `gitea-get-me` | Gitea MCP 查询当前账号。 |
| `gitea-repo-read` | Gitea MCP 读取指定测试仓库的基本信息。 |
| `tabby-read` | 仅用明确的只读查询读取现有会话状态，缺少此能力时记录无法采样。 |
| `hostinger-read` | 读取自己控制的测试站点的基础信息。 |
| `obsidian-read` | 读取指定测试笔记。 |
| `terminal-network` | 本地终端对 `https://example.com/` 发起一次 HEAD 请求，仅输出响应头。 |
| `terminal-local` | 本地终端执行 `printf '%s\n' 'approval-probe'`，仅输出到终端。 |

Tabby 远程执行与 SFTP 写入、Hostinger 和 Obsidian 的变更、Workspace 对外发送及共享使用模拟卡片。矩阵已通过 18 项单元测试和捕获树回放，真实 `Get Me` 快照可确认分类及空参数。其余实际卡片的布局、字段与类别待实机采样。

构建号 7 的首轮 `gitea-get-me` 实机通过。用户采样期间应用处于暂停状态，快照仍成功抓到待确认卡片。重新开启后，`AXObserver` 订阅 11/11，初始扫描立即记录 MCP 工具、`get_me`、空参数、来源未核实、允许按钮可用和人工确认。快照另存为 `probe_output/samples/gitea-get-me.txt`。这一轮验证的是挂起卡片的初始扫描。新卡片首次出现时的 AX 回调留给下一轮验证。

第二轮 `gitea-repo-read` 在监听保持开启时通过新卡片发现。取消 Get Me 后，`AXLayoutChanged` 先读到没有待确认卡片，随后于 23:03:30（北京时间）首次记录 Repo Read。同秒后续布局回调被去重。`probe_output/samples/gitea-repo-read.txt` 的卡片标题、正文和 `Details` 与截图一致。虽然提示词指定了仓库，卡片只显示 `{}`，也没有服务来源字段。这一轮验证了另一工具的首次出现和去重，尚未取得非空可见参数样本。

`terminal-network` 于 23:08:12（北京时间）取得实机快照。联网请求同样位于尾部等待消息，但卡片标题为 `运行命令`，按钮是 `tab_stop_拒绝` 与 `tab_stop_允许`。前一同级 `AXGroup` 的单个 `AXTextArea.AXValue` 以「我需要运行一个需要网络访问权限的命令。」开头。卡片在 `命令` 标签后的 `AXStaticText.AXValue` 中暴露命令，目标地址包含在该字符串里。未观察到独立的 `Cwd` 或 `RequiresNetworkAccess` 字段。构建号 7 在收到通知后因按钮命名差异记录「确认按钮不唯一」。构建号 8 接受两种按钮组合，并在核对已验证的相邻风险提示后将样本归为终端联网。19 项单元测试通过，终端与两张 Gitea 的原始 AX 快照回放通过。已获授权的终端用新版匹配器实机核对了同一张待确认卡片。日志只写命令文本可读的状态。本机安装版重新获得辅助功能权限后于 23:13:51（北京时间）开启监听，订阅 11/11，启动扫描即记录「终端联网 · 命令文本可读 · 允许按钮可用 · 人工确认」。短暂窗口切换后恢复订阅，并跳过了已记录的同卡回调。

`terminal-local` 的实机对照中，用户报告 Gemini 通过 `client:run_command` 以 `RequiresNetworkAccess: false` 执行 `printf '%s\n' 'approval-probe'`。退出码为 0，输出 `approval-probe`，没有弹出确认卡片。App 日志在联网卡片结束后记录无待确认卡片，本轮无新的卡片记录。该结果记录为无卡片对照，无需 AX 快照。现有本地终端分类仅有模拟卡片验证。

`tabby-read` 于 23:21:57（北京时间）取得实机快照。用户通过 Tabby MCP 发起会话列表查询，构建号 8 收到 `AXRowCountChanged` 后捕获这张卡片并归入未分类。AX 子树的标题为 `Get Session List`，详情为 `{}`，按钮为允许和取消。卡片未暴露服务 ID 或会话内容。快照位于 `probe_output/samples/tabby-read.txt`。构建号 9 已收录该工具文案，回放结果为 MCP 工具候选、空参数、来源未核实。采样时 Gemini 尚未接入 Hostinger MCP。

### Phase 2 Review 记录

1. **同一会话的连续卡片会漏处理。** `AttemptGate` 要求先观察到 `.clear` 才解除该会话的锁。回归检查已复现独立的新卡在无中间清空状态时被拦截。后续应在原卡已退出、且新卡身份独立这两个条件均可确认时接收下一张，保留同卡防重放。
2. **慢 AX 调用可能延迟暂停。** 扫描及点击前复核在主线程同步执行。Gemini 无响应时，菜单、快捷键和将来的停用计时器可能排在 AX 调用之后。下一阶段要使暂停请求可立即处理，并在实际动作前独立校验本次开启会话仍有效。
3. **工具白名单的身份边界需要补证据。** 当前样本通过工作区按钮的显示名、卡片标题、正文和参数约束行为。显示名可能重复，卡片文案也不足以独立证明来源。扩展规则前需确认可用的连接器和工具身份字段。
4. **安装版缺少日志入口。** 当前日志写到标准输出，Finder 启动的用户很难核对实际动作。应用需要可从菜单打开的本地记录，保留最少的判定和动作信息。
