# SwiftUI 与 shadcn 对齐计划

以固定提交的 shadcn Base UI / Nova 为默认参考，逐项核对 SwiftUI registry。保留 iOS 14、macOS 11 的最低版本。组件清单见[逐项审计](swiftui-parity-audit.md)，当前状态和验证证据见[对齐进度](swiftui-parity-progress.md)。截图用例由 [Actions 采集配置](../shadcn/validation/plan.json)维护。

## 对齐与验收

| 阶段 | 验收内容 |
| --- | --- |
| 核对上游 | 固定 shadcn 版本，记录组件、变体、状态、示例、主题及视口。核对 slot、受控状态、关闭和复开规则、交互状态以及 token 所用的角色和计算公式。没有对应示例时在逐项审计中注明。 |
| 验证交互和语义 | 从真实入口覆盖适用的触控、硬件键盘、焦点进入和归还、禁用项跳过、选择及 VoiceOver。按平台记录哪些行为已测，并对需要更高系统版本的能力单独验证最低版本的兼容路径。 |
| 审查外观 | 在 iOS 模拟器采集适用状态的深浅色，按逻辑尺寸与 shadcn 对照。对应的 macOS 行为用原生窗口或测试程序验证。遇到平台渲染差异，记录来源、计算方式、实测结果和处理决定。 |
| 回归与交付 | 日常回归与同平台已发布基准做像素比对。Review 复拍并产出候选截图、shadcn 对照和差异图，合并后按已批准的范围发布。分别记录专项通过、PR 检查、合并和基准发布状态。 |

保持上游 token 的角色和公式，验证自定义配色和实时切换主题。禁止为了消除截图差异而写死颜色、透明度、尺寸或增加平台特例。记录的 Web 与 iOS 渲染差异不改变同平台的回归标准。

对可拒绝关闭的受控弹层，验收调用方拒绝点遮罩关闭时弹层保持打开、焦点留在弹层内，随后接受 Escape 或程序化关闭时只通知一次。退场过程中实际复开时，旧关闭不得抢回焦点或发送过期通知。用原生事件验证最终关闭后，实际触发器可直接用键盘再次打开。

SwiftUI 的公开组件和 slot 使用 Compose 的拼写，例如 `SheetTrigger`、`InputOTP`。与 Apple 框架重名时放在 `Shadcn` 下，例如 `Shadcn.Button`、`Shadcn.Calendar`。旧的 `Foundation…` 调用迁移到新的公开名称。每个组件验收时对照现有 slot 和 Compose 实现，使用共同名称验证 Swift Package 与独立 registry 安装。缺少等价 slot 或组件结构时，随该组件的行为对齐一起补齐并验收。

按现有优先级完成 Tabs、Menubar、Navigation Menu 与弹层焦点，再验收 Combobox、Select、Calendar、Toast、Carousel 和 Theme，之后继续覆盖其余 registry 条目。各阶段按实际证据更新进度，待测项保留到对应状态验证完成。 [组件验收 SOP](shadcn-component-sop.md)

### Navigation Menu 键盘边界

在 iPhone 紧凑宽度与 iPad 常规宽度分别验证 LTR 和 RTL。启用的分组应能打开，即使分组为空或操作全部禁用。打开后验证方向键能转到相邻的启用分组，Escape 关闭并把焦点还给实际开启的触发器，选择回调保持零次。有可用操作时，进入首个可用项并跳过禁用项。另测触发器刚好排下、必须横向滚动和窗口缩放后重新排布，按实际键盘输入记录进入、跳过、归焦和复开结果。

### Sidebar 紧凑态焦点边界

在紧凑宽度使用真实键盘分别验证 LTR 和 RTL。打开前让背景输入框获得焦点并输入对照文本。开启 Sidebar 后，Tab 与 Shift+Tab 的焦点停留在侧栏，键入不得改动背景字段。分别验证 Escape、关闭按钮和遮罩关闭成功后返回实际触发器，并能直接复开。受控宿主拒绝关闭时，侧栏和焦点均保持在当前交互中。常规宽度的侧栏与内容可同时操作。现有 AppKit 原生证据在两个方向均观察到紧凑态背景接收键入，暂只认可已实测的边缘、受控快捷键和触控关闭范围。 [原生焦点记录](https://github.com/csdog/compose-foundation/actions/runs/47131499982/job/144342154200)

### Table 行内操作与 RTL

先验收说明文字在现有列宽内换行以及页脚的宽度、对齐和主题。验证阿拉伯语列顺序与金额的物理右对齐。行菜单使用稳定的行标识，排序前后从可见控件打开原生菜单并执行操作，核对命中的数据行、父行与子控件的无障碍行为，以及横向滚动后的操作位置。旧分支提出的自定义单元格闭包和字体权重由独立能力验收。对于 shadcn 页脚的跨列单元格，单独核对真实跨度的布局和无障碍语义。

### iPhone 真机 VoiceOver 验收

用 Xcode 为同一份审计应用签名，在连接的 iPhone 上运行。复用 XcodeGen 的 `ComposeFoundationAudit` 应用 target 和审计场景，在运行 Scheme 中设置启动参数。先打开 VoiceOver 和字幕面板，录下字幕与操作结果。模拟器的无障碍树、Accessibility Inspector 审计和全键盘控制各自保存结果。macOS VoiceOver 的字幕或朗读记录单独记为 macOS 证据。 [审计 target 模板](https://github.com/csdog/compose-foundation/blob/8ffd0e64c5a01152de52e0826d1332942b658a95/shadcn/iosApp/validation/ChoiceGroupsUITests.yml) · [Xcode 真机运行](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices) · [VoiceOver 设置](https://support.apple.com/guide/iphone/change-your-voiceover-settings-iphfa3d32c50/ios)

| 用例 | 手势与验收证据 |
| --- | --- |
| 原生按钮对照 | 在 iOS 17 及以上复用 `--sheet-trigger-fka --sheet-stock-native-control` 的 Target 与 Neighbor。若待验提交还未包含该入口，复用其审计夹具再构建一次。先单点 Target，右扫到 Neighbor，左扫回 Target，再双击。录下三个目标的朗读，核对 Target 激活一次、Neighbor 为零。在同一构建继续验组件。对照未建立时记录阻塞原因，组件朗读保持待验。 [原生按钮夹具](https://github.com/csdog/compose-foundation/blob/5b446cc3188d80f43af0490f63bf9a4283934842/shadcn/iosApp/validation/AuditFixtures.swift) · [iPhone VoiceOver 手势](https://support.apple.com/guide/iphone/use-voiceover-gestures-iph3e2e2281/ios) |
| Tabs | 用 `--tabs-interaction` 和 `--tabs-manual-interaction`。轻扫核对标签顺序、当前选中和禁用语义。双击一个可用标签后，核对新选中提示、对应面板和绑定结果。 |
| 弹层 | 用 `--overlay-focus` 验 Dialog、Sheet，另用 `--popover-focus`、`--drawer-focus`。双击打开后核对标题和关闭操作可读。模态显示期间核对背景控件遍历边界；关闭后核对朗读回到原触发器、关闭回调一次，并能从该触发器再次打开。 |
| 菜单与分组选择 | 用 `--menus-interaction`、`--choice-groups-interaction`。轻扫核对适用的组标题、禁用及选中项。选中可用项后核对触发器、朗读的当前值与选择结果；多选再核对移除按钮的名称和移除后的值。 |

每用例记录源码与夹具提交、设备型号和系统版本、语言及 VoiceOver 设置、场景和手势顺序、原始字幕或音频及时间戳、焦点或绑定结果、回调次数、结论与证据链接。只记录证据实际覆盖的组件、样式与系统。 [Apple 无障碍测试文档](https://developer.apple.com/documentation/accessibility/performing-accessibility-testing-for-your-app)

### iOS 27 模拟器 VoiceOver 候选

工具链支持时，用 Xcode 27 的 `XCUIVoiceOverService` 实际读取 VoiceOver 焦点和朗读，再发送 VoiceOver 导航和激活。GitHub Actions 的 `xcode-27` 镜像包含 Xcode 27.2 及预置 iOS 27.2 模拟器。先在同一普通双按钮场景验证 Amber → Cobalt → Amber 的朗读与焦点，并确认仅 Amber 激活一次。保留 XCTest 结果、工具链和运行时版本、收到的焦点与朗读记录。iOS 27.0 的先前试跑未取得朗读，另一次连普通按钮也返回系统错误 Code 3。iOS 27.2 的普通按钮对照已确认 VoiceOver 开启，但仍收到无语音和向前导航 Code 3，未建立模拟器读屏验收通道。iPhone 真机流程覆盖设备及目标系统的独立证据。 [iOS 27.2 原始日志](https://github.com/csdog/compose-foundation/actions/runs/47270526828/job/144831772036) [iOS 27.0 朗读日志](https://github.com/csdog/compose-foundation/actions/runs/46619818745) · [iOS 27.0 普通按钮日志](https://github.com/csdog/compose-foundation/actions/runs/46625291385) [Apple Xcode 27 说明](https://developer.apple.com/documentation/xcode-release-notes/xcode-27-release-notes) · [GitHub runner 镜像](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md)

### macOS VoiceOver 自动化候选

在有活跃 GUI 会话且系统已允许 VoiceOver 自动化的 Mac 上，复用 Amber 和 Cobalt 两个原生按钮。可通过系统 VoiceOver 的 AppleScript 接口操作，使用 Guidepup 的 `spokenPhraseLog()` 或系统字幕面板保存实际朗读。先核对朗读顺序为 Amber、Cobalt、Amber，再用 VoiceOver 激活 Amber，核对只触发一次且 Cobalt 为零。公开的托管 runner 示例覆盖光标命令。按该双按钮对照结果判断本仓库的 Mac 朗读环境，单独记录会话、输入与朗读取证情况。 [Apple VoiceOver 自动化设置](https://support.apple.com/guide/voiceover/cpvougen/mac) · [Guidepup 朗读日志](https://github.com/guidepup/guidepup/blob/77fc318b78e95384fb1b03dd0b9e923b64e9cf27/src/macOS/VoiceOver/VoiceOverCaption.ts) · [托管 runner 光标示例](https://github.com/guidepup/macos-15-automation-error-demo/actions/runs/27093687605) · [双按钮对照](https://github.com/csdog/compose-foundation/blob/effeccfa61732601dd7ab8385c33df26117ff27c/shadcn/iosApp/validation/MacVoiceOverStockAudit.swift)

## SwiftUI 动画对齐

逐项核对同一固定版本的 shadcn Base UI / Nova，记录触发条件、起止状态、持续时间、延迟、缓动或弹簧、位移方向、缩放和透明度。先验证上游定义和运行结果，再复用 SwiftUI 的共享动效规则。有明确上游动效的状态按其语义实现。上游无动效的状态保持即时更新。记录原生手势和渲染差异及其原因，避免为逐帧像素匹配写死偏移、透明度或时长。

| 优先级 | 组件与验收用例 |
| --- | --- |
| 1 | Sheet、Dialog、Alert Dialog、Drawer、Popover，以及 iOS 上复用 Dialog 的 Command Dialog。先用 Sheet 验证开合及面板与遮罩的动画顺序，再覆盖其他弹层。验证快速开关、动画中反向、键盘和遮罩关闭、触发器焦点归还及关闭回调只调用一次。Drawer 另测拖动、取消和释放后的回弹或关闭。 |
| 2 | Accordion、Collapsible、Tabs、Menubar、Navigation Menu、Dropdown Menu、Select、Combobox。验收适用的展开与收起、选中指示、分组和子菜单切换。快速切换时核对状态、可点击区域和焦点。 |
| 3 | Carousel、Toast、Progress、Spinner、Skeleton。验收跟手拖动、反向和吸附，Toast 队列进出场和超时，进度值更新，以及持续动效在隐藏或离场后的停止。按同样标准检查 registry 其余组件，并在逐项审计中标记无动效的状态。 |

Carousel 的双触点场景先用 UIKit 原始记录校准输入。首拖松手后 100 ms 内按下主触点，再按下并松开第二根手指，最后松开主触点。按阶段对照录屏，确认主触点持续按住时页面停在中间位置，最后一次松手后才吸附，选中值与点击计数正确。托管 iOS 模拟器的 WDA 已接受请求，但实测制造了额外触点，且两次请求间的交接超过 100 ms。如有可用真机，使用同一审计场景用实际手指复验，保留原始 UIKit 记录与屏幕录像。模拟器可继续覆盖单指跟随与吸附。 [双触点原始证据](https://github.com/csdog/compose-foundation/actions/runs/47279861366/artifacts/15816194529)

Sheet 的首个参考用例使用默认右侧面板。固定上游的 Nova 面板在开合时同时过渡透明度和位移，位移量为 `2.5rem`，时长为 200 ms，缓动为 `ease-in-out`。遮罩单独做 150 ms 的透明度过渡。先按这两个时间轴分别测量，再验证其他边缘和 RTL。当前 `main` 的 SwiftUI Sheet 由系统 `.sheet` 呈现，先记录系统动画的实测表现，再评估自定义边缘面板的对齐与兼容路径。 [上游 Sheet](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/bases/base/ui/sheet.tsx#L26-L57) · [Nova 样式](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/styles/style-nova.css#L1080-L1086)

- **原生交互和辅助功能。** 按组件适用范围覆盖触控、硬件键盘、RTL 和 VoiceOver。普通模式与系统“减少动态效果”分别验证，减少或去除非必要运动时，最终状态、焦点、手势结果和回调仍应正确。验证 iOS 14 和 macOS 11 的兼容路径，并在适用的 macOS 原生窗口中验证生命周期与焦点。
- **采集和判断。** 用 iOS 模拟器录制实际操作，以输入事件或明确的可见状态变化对齐时间轴，保留原始帧时间。对照触发前、进入或退出起点、中间帧、结束帧和稳定态。记录设备、系统、主题、帧率、上游提交和实际时差。跨平台对比评估运动、时间和状态语义，同平台回归使用已审核的关键帧及按用例验证的录屏容差。首次 Review 验证深浅色和复拍稳定性。 [动画逐帧对照 SOP](shadcn-component-sop.md#动画逐帧对照)
- **系统 Sheet 越过裁剪边界。** 面板上沿不可见时，用正文的文字位置确认移动面板是否在既有时间窗内经过参考位置。识别字形使用 sRGB 中的线性光中点以保留抗锯齿像素。仍要求相邻两帧沿开场方向跨越参考位置，最终比较仍使用原始像素。保留原先通过与明确错过时间窗的录屏对照。 [原生比较与回归](https://github.com/csdog/compose-foundation/pull/96)
- **审核和基准。** Review 附上 iOS 候选关键帧、时间轴、可用的 shadcn 对照，以及相对已发布 iOS 动画基准的差异。通过审核并合入后，按批准的范围发布到基准仓库的 `animations/swiftui-ios/`。静态截图继续按现有规则验收，macOS 记录原生运行结果。按用例在进度中关联源码、参考版本、运行和发布结果。

## 平台渲染差异与处理决定

| 组件与状态 | 上游语义与实测 | 处理决定与回归 |
| --- | --- | --- |
| Popover 默认收起态，深色 Nova 描边触发器 | 上游用 `dark:bg-input/30`。默认 `input` 是 15% 白色，取 30% 后以 4.5% 白色叠到 `#0A0A0A`。Chromium 156 中等价的 RGBA 表达式和 shadcn 样式均输出 `#141414`，透明画布取样得到 8 位 alpha 为 11。旧 iOS 实拍输出 `#151515`。 [上游样式](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/styles/style-nova.css#L157-L159) · [iOS 基准](https://github.com/csdog/compose-foundation-baselines/blob/2a915c196e0bf69ab65c00f736c96e3727655210/mobile/swiftui/popover/Index.md) | 接受跨平台渲染的一个灰阶差。SwiftUI 使用 `input.opacity(0.3)`，保留主题可配置性。iOS 仍与已发布的 iOS 基准比对。 [修正 PR](https://github.com/csdog/compose-foundation/pull/6) · [专项回归](https://github.com/csdog/compose-foundation/actions/runs/46134149600) |
| Select 默认和分组初始态，深色 Nova | 固定上游触发器使用 `dark:bg-input/30`。两端画布采样均为 `#0A0A0A`。iPad mini 实拍的默认与分组填充为 `#151515`，固定 shadcn 对照为 `#141414`。禁用触发器两端均为 `#0F0F0F`。 [原生截图](https://github.com/csdog/compose-foundation/actions/runs/46616864639/artifacts/15475470120) · [shadcn 对照](https://github.com/csdog/shadcn-baselines/tree/3369d6e3dfaee687b5e4a130fa3a05a6dd1ee1ce/select) | 保留 `input.opacity(0.3)`，让主题颜色与实际背景继续参与合成。默认与分组的一灰阶差采用与 Popover 相同的处理决定。 |
| Tabs 默认态，Nova 横向轨道 | 上游 Nova 默认轨道为 32 CSS px，标签用 `text-sm`。iPhone 17 Pro（iOS 26.2）默认字号下，加入字号缩放和最小触控宽度前后的 Home / Disabled 浅色和深色截图逐像素一致。 [上游样式](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/styles/style-nova.css) | SwiftUI 让默认 14 pt 文字按 Dynamic Type 缩放，轨道随标签增高。标签背景外的触控区域至少为 44 × 44 pt。 |
| Tabs 默认态，深色 Nova 选中填充 | 将 `input` 的 15% 白色乘以 0.3 后叠在 `#262626` 轨道上。选中填充内部 `(34, 32)` 在 shadcn 参考图中为 `#2f2f2f`，在 iPhone 17 Pro（iOS 26.2）中为 `#303030`。 [shadcn 参考图](https://github.com/csdog/shadcn-baselines/blob/3d48a3317291a3d33ae3102542b3120973aad043/tabs/tabs-default-initial-dark.png) | SwiftUI 继续用 `input.opacity(0.3)`，让自定义 `input` 和轨道配色参与合成。接受渲染的一灰阶差。 |
| Button 与 Tabs 默认态，浅色 Nova 前景 | shadcn 参考图的文字实心像素可见 `#000000`。SwiftUI 使用默认前景 token `#0a0a0a`，iPhone 17 Pro 实拍的 Button 箭头内部可采到同一色值。字形像素另受各平台抗锯齿影响。 [Button 参考图](https://github.com/csdog/shadcn-baselines/blob/3d48a3317291a3d33ae3102542b3120973aad043/button/button-variants-initial-light.png) · [Tabs 参考图](https://github.com/csdog/shadcn-baselines/blob/3d48a3317291a3d33ae3102542b3120973aad043/tabs/tabs-default-initial-light.png) | 浅色截图使用默认 Nova 配色，保留前景 token 的差异。 |
| Card、Dialog、Alert Dialog 的 Nova 页脚与深色内嵌描边控件 | 固定 Nova 样式对这三种页脚使用 `bg-muted/50`，深色描边按钮和输入框使用 `bg-input/30`。Calendar PR #58 的旧堆叠分支在默认深色页脚和内嵌控件使用了 `#1e1e1e`、`#212121`、`#272727`。这些值取自特定背景，切换主题后应按当前背景重新合成。 [页脚样式](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/styles/style-nova.css#L243-L266) · [描边样式](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/styles/style-nova.css#L157-L159) | 候选使用 `muted.opacity(0.5)` 和 `input.opacity(0.3)`。原生验收覆盖普通 Card、页脚及两种对话框，分别核对默认深浅色和彼此不同的自定义 `muted`、`secondary`、`input`。记录各背景的渲染实测后再审批基准。 [PR #58](https://github.com/csdog/compose-foundation/pull/58) |
| Calendar Nova 范围态的网格与画布 | 固定 Base UI 参考的日期选中块约 28 px。iPad 实拍的日期高亮同为 28 pt，原生日格相邻中心约横向 44 pt、纵向 46 pt。两个月竖排时，iOS 画布为 720 × 680，控件下缘在 y619 附近，上游审核图为 720 × 532，下缘在 y508 附近。 [固定版 Calendar](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/bases/base/ui/calendar.tsx) · [iPad Review](https://github.com/csdog/compose-foundation/actions/runs/47266802753/artifacts/15812616779) | 保留按字号增长的高亮与原生 44 pt 行高，避免相邻日期点按区重叠。跨平台报告保留完整画布并排展示。每周范围外缘圆角和竖排月份的全局翻页位置分别按上游行为验收。 |
| Calendar Nova 多月的全局翻页按钮 | 固定上游将 Previous 和 Next 放在全局顶部。当前 SwiftUI iPad 的竖排范围截图将 Next 放到了第二个月的标题行。 [固定版 Calendar](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/bases/base/ui/calendar.tsx) · [当前 iPad Review](https://github.com/csdog/compose-foundation/actions/runs/47292926712/artifacts/15822262045) | 让 Nova 的两个全局按钮留在首行。验收竖排、横排、RTL、末行未填满和日期边界，同时保持 44 pt 触控区与月份、年份菜单的键盘入口。 |
| Collapsible Nova 展开态的触发器与画布 | 两个示例都用 `ghost` 图标按钮。Web 展开态截图的图标区域有底色，SwiftUI iPhone 的静止触发器背景透明。画布分别为 720 × 520 与 402 × 520，展开内容均有地址和商品两行。 [固定 shadcn 示例](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/examples/base/collapsible-demo.tsx) · [iOS Review](https://github.com/csdog/compose-foundation/actions/runs/47287576172/artifacts/15822755824) | 保留生产 `ghost` 样式和原生触控布局，按原画布展示两端差异。后续分别核对静止、指针悬停和按压态，避免用固定底色追齐参考图。 |

用固定 Neutral v4 token 在 Chromium 156 绘制独立色块，默认深色 Card 底为 `#171717`，页脚叠加后为 `#1f1f1f`。同一个 `input/30` 在正文和页脚分别渲染为 `#222222` 和 `#292929`。将 `muted`、`secondary`、`input` 分别设为红、蓝、绿后，页脚为 `#971717`，页脚上的描边填充为 `#695d10`。色块记录用于核对主题角色和背景合成。完整组件的参考 PNG 及 SwiftUI 实拍仍使用各自的采集用例。 [固定 Neutral token](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/public/r/colors/neutral.json)

新增记录时标明组件和状态、固定的参考来源、同一采样区域的实测值、已确认的原因和处理决定。复核时只在证据支持的范围内确认差异。
固定版本的 Base UI Command 没有页脚 slot。SwiftUI 的可选 Command 页脚按 Nova 页脚表面使用 `muted.opacity(0.5)`。验收使用显著不同的自定义 `muted`、`secondary` 和 `input`，并核对浅色和深色。 [上游 Command](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/bases/base/ui/command.tsx) · [Nova 页脚样式](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/styles/style-nova.css#L475-L481)

Nova Radio Group 的 iPhone 实拍使用 44 pt 的原生可点击行，行间距 2 pt。浅色默认态中，连续指示器边缘的间距为 46 px，上游为 24 px。保留各行独立触控范围，按指示器、标签和选择状态分别对照。 [截图 Review](https://github.com/csdog/compose-foundation/actions/runs/47344018898/artifacts/15845894127)

Nova Input 的同坐标实测显示有主题角色差异。深色普通态在 x250、y39 为 SwiftUI `#171717`、shadcn `#141414`。禁用态在 x250、y70，深色分别为 `#111111`、`#181818`，浅色分别为 `#ffffff`、`#f8f8f8`。上游普通态采用浅色透明和深色 `input/30`，禁用态采用浅色 `input/50` 和深色 `input/80`，并对整个禁用输入框应用 50% 不透明度。原生候选按同样的主题公式处理。占位文本的色彩差异仍需独立检查原生编辑器。 [上游样式](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/styles/style-nova.css#L676-L679) · [iPhone 复验](https://github.com/csdog/compose-foundation/actions/runs/47346982419)
