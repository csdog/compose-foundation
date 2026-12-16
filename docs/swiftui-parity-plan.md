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

对可拒绝关闭的受控弹层，先验证调用方拒绝关闭时面板保持打开、焦点留在面板内。接着接受关闭，核对仅发送一次关闭回调、焦点归还实际触发器，并能直接复开。退场中反向打开时，旧的关闭完成回调不得抢回焦点或发送过期通知。分别验收真实触控与硬件键盘。

SwiftUI 的公开组件和 slot 使用 Compose 的拼写，例如 `SheetTrigger`、`InputOTP`。与 Apple 框架重名时放在 `Shadcn` 下，例如 `Shadcn.Button`、`Shadcn.Calendar`。旧的 `Foundation…` 调用迁移到新的公开名称。每个组件验收时对照现有 slot 和 Compose 实现，使用共同名称验证 Swift Package 与独立 registry 安装。缺少等价 slot 或组件结构时，随该组件的行为对齐一起补齐并验收。

按现有优先级完成 Tabs、Menubar、Navigation Menu 与弹层焦点，再验收 Combobox、Select、Calendar、Toast、Carousel 和 Theme，之后继续覆盖其余 registry 条目。各阶段按实际证据更新进度，待测项保留到对应状态验证完成。 [组件验收 SOP](shadcn-component-sop.md)

验收 Nova Calendar 多月布局时，在 LTR 和 RTL 中分别切换同排与堆叠。月份标题在同排对齐，前后两枚按钮位于首行的逻辑起点和终点。键盘聚焦下一月按钮后实际拖动 macOS 窗口边缘，检查原焦点保持、一次按键只推进一个月、所选日期保持原值。月份和年份菜单分别验证范围过滤、方向键高亮、Return 选择和 Escape 退出。

iPad 的 Calendar 日期网格需分别复验普通硬件键盘和系统「完全键盘控制」。旧版在普通模式下通过方向键跨月、Return 和 Space 提交，开启完全键盘控制后日期网格未通过同样的焦点和激活路径。普通模式复验使用 `shadcn/iosApp/validation/verify_calendar_keyboard.py`，传入模拟器 UDID 和 idb companion 地址。完全键盘控制和 VoiceOver 按当前版本实测更新。[普通硬件键盘记录](https://github.com/csdog/compose-foundation/actions/runs/46114246221/job/140884398533) · [完全键盘控制对照](https://github.com/csdog/compose-foundation/actions/runs/46128710323/job/140929013721)

## Code Block 复制按钮验收

`CodeBlockCopyButton` 使用 Compose 的 slot 名称，可放入调用方的代码块标题或操作区。用 Swift Package 和独立 SwiftUI registry 验证公开入口。保留 iOS 14、macOS 11 的部署目标。用包含空白、换行和 Unicode 的内容验证剪贴板逐字节一致。核对复制后的可访问性标签和反馈，反馈应在超时、视图离开或输入字节改变时复位。输入替换用 Unicode 规范等价但 UTF-8 字节不同的文本。禁用后激活按钮，剪贴板应保留原内容。在 iPhone 模拟器和 macOS 原生窗口分别验收适用行为。

## Tooltip 验收

在 macOS 验证 Nova 提示的悬停延迟、移出取消、Escape 关闭以及按键透传，并保留非 Nova 调用的系统帮助。在 iOS 核对短按、长按、超时关闭、禁用和无障碍提示，分别采集深浅色的展开与收起画面。RTL、窄窗口避让和实际 VoiceOver 分别记录结果。 [PR #34](https://github.com/csdog/compose-foundation/pull/34)

对照上游禁用按钮示例，区分按钮本身和 Tooltip 触发区域的禁用状态。SwiftUI 在按钮上先应用 `.disabled(true)`，再将 Tooltip 附加到它的外层区域，悬停仍显示不可用原因。把 `.disabled(true)` 应用到整个 Tooltip 组合，则禁止提示出现。macOS 用实际指针分别核对这两种边界。 [固定上游示例](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/examples/base/tooltip-disabled.tsx)

## Chart 轴线验收

用 iPad mini 对照六个月柱形图的五条等距水平线、纵轴范围和月份缩写。网格使用当前主题边框色的 50% 不透明度。另用 300 pt 宽度、完整月份名和大字体检查截断后的仍可读文字与刻度居中对齐，标签不会重叠或超出图表。未配置轴线的调用保持既有布局。选点和无障碍摘要继续使用完整月份及序列名。 [PR #73](https://github.com/csdog/compose-foundation/pull/73)

## Sidebar 验收

在紧凑和宽窗口中分别检查 LTR／RTL 的逻辑起止边。通过鼠标和默认 Command-B 核对受控状态切换，验证紧凑态 Escape 和点遮罩关闭，并保留原初始化器以及关闭快捷键的配置。iOS 采集收起态的深浅色截图。 [PR #69](https://github.com/csdog/compose-foundation/pull/69)

## Theme 与 Input 预设验收

Input 的绘制高度走每套固定 shadcn 样式的尺寸角色，并随 Dynamic Type 调整。独立验收最小 44 pt 触控范围、错误与编辑状态、切换预设后的文本及保存计数。中心点击继续由原生编辑器处理，并验证公开调用方的 `.focused` 可以在已编辑状态请求或清除焦点。iOS 15 起额外验收未绘制区域收到的触摸。保留 iOS 14 与 macOS 11 的现有安装目标。 [固定上游样式](https://github.com/shadcn-ui/ui/tree/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/styles)

实时切换另行验证。在同一个原生编辑器内键入，保持调用方的 `.focused` 为 true，切换默认主题 → Mira → 默认主题，每次切换后继续键入。核对同一编辑器的标识、完整文本和开始／结束编辑的次数，最后显式清除焦点。先在原生 SwiftUI TextField 上确认模拟器能稳定接收带大小写的硬件键，再执行组件用例。记录 iPhone 实测、旧系统及实际辅助技术操作各自的验收结果。 [本次原生验收入口](https://github.com/csdog/compose-foundation/blob/84e16cd42f1598758b2f62ddadd6aaec85563fdb/.github/workflows/component-baselines.yml#L95-L159)

## SwiftUI 动画对齐

逐项核对同一固定版本的 shadcn Base UI / Nova，记录触发条件、起止状态、持续时间、延迟、缓动或弹簧、位移方向、缩放和透明度。先验证上游定义和运行结果，再复用 SwiftUI 的共享动效规则。有明确上游动效的状态按其语义实现。上游无动效的状态保持即时更新。记录原生手势和渲染差异及其原因，避免为逐帧像素匹配写死偏移、透明度或时长。

| 优先级 | 组件与验收用例 |
| --- | --- |
| 1 | Sheet、Dialog、Alert Dialog、Drawer、Popover，以及 iOS 上复用 Dialog 的 Command Dialog。先用 Sheet 验证开合及面板与遮罩的动画顺序，再覆盖其他弹层。验证快速开关、动画中反向、键盘和遮罩关闭、触发器焦点归还及关闭回调只调用一次。Drawer 另测拖动、取消和释放后的回弹或关闭。 |
| 2 | Accordion、Collapsible、Tabs、Menubar、Navigation Menu、Dropdown Menu、Select、Combobox。验收适用的展开与收起、选中指示、分组和子菜单切换。快速切换时核对状态、可点击区域和焦点。 |
| 3 | Carousel、Toast、Progress、Spinner、Skeleton。验收跟手拖动、反向和吸附，Toast 队列进出场和超时，进度值更新，以及持续动效在隐藏或离场后的停止。按同样标准检查 registry 其余组件，并在逐项审计中标记无动效的状态。 |

Sheet 的首个参考用例使用默认右侧面板。固定上游的 Nova 面板在开合时同时过渡透明度和位移，位移量为 `2.5rem`，时长为 200 ms，缓动为 `ease-in-out`。遮罩单独做 150 ms 的透明度过渡。先按这两个时间轴分别测量，再验证其他边缘和 RTL。当前 `main` 的 SwiftUI Sheet 由系统 `.sheet` 呈现，先记录系统动画的实测表现，再评估自定义边缘面板的对齐与兼容路径。 [上游 Sheet](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/bases/base/ui/sheet.tsx#L26-L57) · [Nova 样式](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/styles/style-nova.css#L1080-L1086)

Popover 的 iOS 候选沿用单一托管窗口，只对定位后的 SwiftUI 面板做 100 ms 的缩放、透明度和开场位移。先按原规则计算实际方向和夹紧位置，再把已有锚点间距纳入缩放原点。固定上游在 Chromium 156 的中断对照中，开场 40 毫秒时位移约为 −2.54 CSS px、不透明度约为 0.683，Escape 后从退场的零位移和不透明度 1 开始。退场 40 毫秒时重开，重新从 −8 CSS px、95% 缩放和不透明度 0 开始。SwiftUI 候选从当前呈现连续过渡到目标，避免窗口状态或焦点在反向时跳变。iOS 17 的动画完成回调用于清理窗口。更早系统和开启减少动态效果时即时呈现。动画关闭回调只属于仍有效的呈现。离线 Swift 状态模拟核对了重复关闭、反向取消、回调排队后重开、父窗口隐藏及同一场景其他窗口接管 key 的边界。iOS 26.2 已验证 UIKit 窗口的正常关闭、退出中反向和最终归还。硬件键盘、系统减少动态效果、翻转、RTL、外点和实际辅助功能仍需在此候选上复验。当前主分支的 iOS 菜单使用系统呈现，Hover Card 仍走系统 Popover。 [固定上游入口](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/bases/base/ui/popover.tsx)

- **原生交互和辅助功能。** 按组件适用范围覆盖触控、硬件键盘、RTL 和 VoiceOver。普通模式与系统“减少动态效果”分别验证，减少或去除非必要运动时，最终状态、焦点、手势结果和回调仍应正确。验证 iOS 14 和 macOS 11 的兼容路径，并在适用的 macOS 原生窗口中验证生命周期与焦点。
- **VoiceOver 验收证据。** iOS 模拟器的无障碍树、触控和全键盘控制分别记录。实际读屏在有 VoiceOver 的设备上验收。先用两个系统 SwiftUI 按钮确认左右轻扫能切换朗读目标，双击只激活当前按钮一次，再在同一构建验收组件。Tabs 核对选中与禁用提示、面板内容和遍历顺序。弹层核对打开后读到标题、关闭后读回触发器。菜单和分组选择核对组标题、禁用项、选中项及返回触发器。记录设备、系统、触发手势、朗读内容与操作结果。 [Apple 无障碍测试文档](https://developer.apple.com/documentation/accessibility/performing-accessibility-testing-for-your-app)
- **采集和判断。** 用 iOS 模拟器录制实际操作，以输入事件或明确的可见状态变化对齐时间轴，保留原始帧时间。对照触发前、进入或退出起点、中间帧、结束帧和稳定态。记录设备、系统、主题、帧率、上游提交和实际时差。跨平台对比评估运动、时间和状态语义，同平台回归使用已审核的关键帧及按用例验证的录屏容差。首次 Review 验证深浅色和复拍稳定性。 [动画逐帧对照 SOP](shadcn-component-sop.md#动画逐帧对照)
- **系统 Sheet 越过裁剪边界。** 面板上沿不可见时，用正文的文字位置确认移动面板是否在既有时间窗内经过参考位置。识别字形使用 sRGB 中的线性光中点以保留抗锯齿像素。仍要求相邻两帧沿开场方向跨越参考位置，最终比较仍使用原始像素。保留原先通过与明确错过时间窗的录屏对照。 [原生比较与回归](https://github.com/csdog/compose-foundation/pull/96)
- **审核和基准。** Review 附上 iOS 候选关键帧、时间轴、可用的 shadcn 对照，以及相对已发布 iOS 动画基准的差异。通过审核并合入后，按批准的范围发布到基准仓库的 `animations/swiftui-ios/`。静态截图继续按现有规则验收，macOS 记录原生运行结果。按用例在进度中关联源码、参考版本、运行和发布结果。

## 平台渲染差异与处理决定

| 组件与状态 | 上游语义与实测 | 处理决定与回归 |
| --- | --- | --- |
| Table 默认及页脚示例，Nova | 固定 shadcn 样式的容器和表头透明，页脚用 `bg-muted/50`。旧 SwiftUI 720 × 520 深色原图在 (360, 30) 和 (360, 90) 采样为 `#262626`、`#171717`，同位置的参考为 `#0a0a0a`。 [上游样式](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/styles/style-nova.css#L1266-L1312) · [旧版对照](https://github.com/csdog/compose-foundation/actions/runs/47307639228/artifacts/15831852608) | #112 让 Nova 容器和表头保持透明，页脚沿用 `muted.opacity(0.5)`，使用主题边框角色绘制行分隔线。以更新后原生图审核和录入基准。 [新版 iPad Review](https://github.com/csdog/compose-foundation/actions/runs/47351694245/artifacts/15852494045) |
| Popover 默认收起态，深色 Nova 描边触发器 | 上游用 `dark:bg-input/30`。默认 `input` 是 15% 白色，取 30% 后以 4.5% 白色叠到 `#0A0A0A`。Chromium 156 中等价的 RGBA 表达式和 shadcn 样式均输出 `#141414`，透明画布取样得到 8 位 alpha 为 11。旧 iOS 实拍输出 `#151515`。 [上游样式](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/styles/style-nova.css#L157-L159) · [iOS 基准](https://github.com/csdog/compose-foundation-baselines/blob/2a915c196e0bf69ab65c00f736c96e3727655210/mobile/swiftui/popover/Index.md) | 接受跨平台渲染的一个灰阶差。SwiftUI 使用 `input.opacity(0.3)`，保留主题可配置性。iOS 仍与已发布的 iOS 基准比对。 [修正 PR](https://github.com/csdog/compose-foundation/pull/6) · [专项回归](https://github.com/csdog/compose-foundation/actions/runs/46134149600) |
| Select 默认和分组初始态，深色 Nova | 固定上游触发器使用 `dark:bg-input/30`。两端画布采样均为 `#0A0A0A`。iPad mini 实拍的默认与分组填充为 `#151515`，固定 shadcn 对照为 `#141414`。禁用触发器两端均为 `#0F0F0F`。 [原生截图](https://github.com/csdog/compose-foundation/actions/runs/46616864639/artifacts/15475470120) · [shadcn 对照](https://github.com/csdog/shadcn-baselines/tree/3369d6e3dfaee687b5e4a130fa3a05a6dd1ee1ce/select) | 保留 `input.opacity(0.3)`，让主题颜色与实际背景继续参与合成。默认与分组的一灰阶差采用与 Popover 相同的处理决定。 |
| Tabs 默认态，Nova 横向轨道 | 上游 Nova 默认轨道为 32 CSS px，标签用 `text-sm`。iPhone 17 Pro（iOS 26.2）默认字号下，加入字号缩放和最小触控宽度前后的 Home / Disabled 浅色和深色截图逐像素一致。 [上游样式](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/styles/style-nova.css) | SwiftUI 让默认 14 pt 文字按 Dynamic Type 缩放，轨道随标签增高。标签背景外的触控区域至少为 44 × 44 pt。 |
| Tabs 默认态，深色 Nova 选中填充 | 将 `input` 的 15% 白色乘以 0.3 后叠在 `#262626` 轨道上。选中填充内部 `(34, 32)` 在 shadcn 参考图中为 `#2f2f2f`，在 iPhone 17 Pro（iOS 26.2）中为 `#303030`。 [shadcn 参考图](https://github.com/csdog/shadcn-baselines/blob/3d48a3317291a3d33ae3102542b3120973aad043/tabs/tabs-default-initial-dark.png) | SwiftUI 继续用 `input.opacity(0.3)`，让自定义 `input` 和轨道配色参与合成。接受渲染的一灰阶差。 |
| Button 与 Tabs 默认态，浅色 Nova 前景 | shadcn 参考图的文字实心像素可见 `#000000`。SwiftUI 使用默认前景 token `#0a0a0a`，iPhone 17 Pro 实拍的 Button 箭头内部可采到同一色值。字形像素另受各平台抗锯齿影响。 [Button 参考图](https://github.com/csdog/shadcn-baselines/blob/3d48a3317291a3d33ae3102542b3120973aad043/button/button-variants-initial-light.png) · [Tabs 参考图](https://github.com/csdog/shadcn-baselines/blob/3d48a3317291a3d33ae3102542b3120973aad043/tabs/tabs-default-initial-light.png) | 浅色截图使用默认 Nova 配色，保留前景 token 的差异。 |
| Shimmer 启用态与字形裁剪 | 固定 shadcn 使用 `background-clip: text`，默认循环 2 秒。macOS 镂空对照中，普通视图和旧禁用路径的中心为蓝色，固定合成组变为红色。切换条件合成组会重建调用方视图并重置计数。 [固定上游](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/content/docs/utils/shimmer.mdx#L25-L53) · [原生对照](https://github.com/csdog/compose-foundation/actions/runs/47082248973/job/144168952723) | #95 候选按视图边界裁剪光带，保留关闭时的合成方式与调用方视图结构。字形裁剪待实现，后续须同时验证启停、系统减少动态效果和调用方状态。 |

新增记录时标明组件和状态、固定的参考来源、同一采样区域的实测值、已确认的原因和处理决定。复核时只在证据支持的范围内确认差异。
