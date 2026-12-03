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

受控弹层要验证调用方拒绝关闭时，弹层保持打开、焦点留在弹层内。随后接受 Escape 或程序关闭时只回调一次。退场期间重新打开时，上一轮回调不得抢回焦点。最终关闭后，用原生按键验证实际触发器可以直接复开。

SwiftUI 的公开组件和 slot 使用 Compose 的拼写，例如 `SheetTrigger`、`InputOTP`。与 Apple 框架重名时放在 `Shadcn` 下，例如 `Shadcn.Button`、`Shadcn.Calendar`。旧的 `Foundation…` 调用迁移到新的公开名称。每个组件验收时对照现有 slot 和 Compose 实现，使用共同名称验证 Swift Package 与独立 registry 安装。缺少等价 slot 或组件结构时，随该组件的行为对齐一起补齐并验收。

按现有优先级完成 Tabs、Menubar、Navigation Menu 与弹层焦点，再验收 Combobox、Select、Calendar、Toast、Carousel 和 Theme，之后继续覆盖其余 registry 条目。各阶段按实际证据更新进度，待测项保留到对应状态验证完成。 [组件验收 SOP](shadcn-component-sop.md)

### 紧凑 Sidebar 的焦点归属

macOS 独立对照已经验证明确归属的触发器关闭后能归焦，并覆盖同步开关、拒绝关闭、遮罩、RTL 和两侧布局。现有公开入口分别接收独立构造的 `Binding<Bool>`。两个绑定可能由同一个 setter 同时写为 true，之后却分别关闭不同的视图。接入时需让子窗口使用 Sidebar 自身拥有的开关，保留现有显式绑定的调用语义，并验收紧凑动画、窗口焦点、切换尺寸和程序化打开。 [macOS 原生对照](https://github.com/csdog/compose-foundation/actions/runs/47216316995)

## SwiftUI 动画对齐

逐项核对同一固定版本的 shadcn Base UI / Nova，记录触发条件、起止状态、持续时间、延迟、缓动或弹簧、位移方向、缩放和透明度。先验证上游定义和运行结果，再复用 SwiftUI 的共享动效规则。有明确上游动效的状态按其语义实现。上游无动效的状态保持即时更新。记录原生手势和渲染差异及其原因，避免为逐帧像素匹配写死偏移、透明度或时长。

| 优先级 | 组件与验收用例 |
| --- | --- |
| 1 | Sheet、Dialog、Alert Dialog、Drawer、Popover，以及 iOS 上复用 Dialog 的 Command Dialog。先用 Sheet 验证开合及面板与遮罩的动画顺序，再覆盖其他弹层。验证快速开关、动画中反向、键盘和遮罩关闭、触发器焦点归还及关闭回调只调用一次。Drawer 另测拖动、取消和释放后的回弹或关闭。 |
| 2 | Accordion、Collapsible、Tabs、Menubar、Navigation Menu、Dropdown Menu、Select、Combobox。验收适用的展开与收起、选中指示、分组和子菜单切换。快速切换时核对状态、可点击区域和焦点。 |
| 3 | Carousel、Toast、Progress、Spinner、Skeleton。验收跟手拖动、反向和吸附，Toast 队列进出场和超时，进度值更新，以及持续动效在隐藏或离场后的停止。按同样标准检查 registry 其余组件，并在逐项审计中标记无动效的状态。 |

Sheet 的首个参考用例使用默认右侧面板。固定上游的 Nova 面板在开合时同时过渡透明度和位移，位移量为 `2.5rem`，时长为 200 ms，缓动为 `ease-in-out`。遮罩单独做 150 ms 的透明度过渡。先按这两个时间轴分别测量，再验证其他边缘和 RTL。已用 `main` 的系统 `.sheet` 记录系统动画。当前候选用 `side:` 选择边缘面板，默认入口继续使用系统 Sheet。边缘面板的 iPad 布局回归修复后，再复验运动顺序、快速复开与旧系统兼容。 [上游 Sheet](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/bases/base/ui/sheet.tsx#L26-L57) · [Nova 样式](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/styles/style-nova.css#L1080-L1086)

- **原生交互和辅助功能。** 按组件适用范围覆盖触控、硬件键盘、RTL 和 VoiceOver。普通模式与系统“减少动态效果”分别验证，减少或去除非必要运动时，最终状态、焦点、手势结果和回调仍应正确。验证 iOS 14 和 macOS 11 的兼容路径，并在适用的 macOS 原生窗口中验证生命周期与焦点。
- **VoiceOver 验收证据。** iOS 模拟器的无障碍树、触控和全键盘控制分别记录。实际读屏在有 VoiceOver 的设备上验收。先用两个系统 SwiftUI 按钮确认左右轻扫能切换朗读目标，双击只激活当前按钮一次，再在同一构建验收组件。Tabs 核对选中与禁用提示、面板内容和遍历顺序。弹层核对打开后读到标题、关闭后读回触发器。菜单和分组选择核对组标题、禁用项、选中项及返回触发器。记录设备、系统、触发手势、朗读内容与操作结果。 [Apple 无障碍测试文档](https://developer.apple.com/documentation/accessibility/performing-accessibility-testing-for-your-app)
- **采集和判断。** 用 iOS 模拟器录制实际操作，以输入事件或明确的可见状态变化对齐时间轴，保留原始帧时间。对照触发前、进入或退出起点、中间帧、结束帧和稳定态。记录设备、系统、主题、帧率、上游提交和实际时差。跨平台对比评估运动、时间和状态语义，同平台回归使用已审核的关键帧及按用例验证的录屏容差。首次 Review 验证深浅色和复拍稳定性。 [动画逐帧对照 SOP](shadcn-component-sop.md#动画逐帧对照)
- **审核和基准。** Review 附上 iOS 候选关键帧、时间轴、可用的 shadcn 对照，以及相对已发布 iOS 动画基准的差异。通过审核并合入后，按批准的范围发布到基准仓库的 `animations/swiftui-ios/`。静态截图继续按现有规则验收，macOS 记录原生运行结果。按用例在进度中关联源码、参考版本、运行和发布结果。

### iPhone 原生验收命令

在 macOS 上从仓库根目录运行，使用 Xcode 26.2 和 iOS 26.2 模拟器。动效验收使用 FFmpeg。脚本自行创建并回收模拟器。

```sh
audit_output="$(mktemp -d)"
bash shadcn/iosApp/validation/probe_overlay_focus.sh "$audit_output/interactions" components iphone
bash shadcn/iosApp/validation/probe_progress_motion.sh "$audit_output/progress"
bash shadcn/iosApp/validation/probe_toast_motion.sh "$audit_output/toast" all
```

交互合批构建一次应用，为 Carousel、Theme、Calendar 和分组选择分别启动夹具。查看 `interactions/results.tsv` 和各用例的验证日志。动效命令保留原始录像、测量结果和运行环境，供回看实际入场、退场和中途反转。Linux 上通过 GitHub Actions 的 macOS runner 执行这些命令。

## 平台渲染差异与处理决定

| 组件与状态 | 上游语义与实测 | 处理决定与回归 |
| --- | --- | --- |
| Popover 默认收起态，深色 Nova 描边触发器 | 上游用 `dark:bg-input/30`。默认 `input` 是 15% 白色，取 30% 后以 4.5% 白色叠到 `#0A0A0A`。Chromium 156 中等价的 RGBA 表达式和 shadcn 样式均输出 `#141414`，透明画布取样得到 8 位 alpha 为 11。旧 iOS 实拍输出 `#151515`。 [上游样式](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/styles/style-nova.css#L157-L159) · [iOS 基准](https://github.com/csdog/compose-foundation-baselines/blob/2a915c196e0bf69ab65c00f736c96e3727655210/mobile/swiftui/popover/Index.md) | 接受跨平台渲染的一个灰阶差。SwiftUI 使用 `input.opacity(0.3)`，保留主题可配置性。iOS 仍与已发布的 iOS 基准比对。 [修正 PR](https://github.com/csdog/compose-foundation/pull/6) · [专项回归](https://github.com/csdog/compose-foundation/actions/runs/46134149600) |
| Select 默认和分组初始态，深色 Nova | 固定上游触发器使用 `dark:bg-input/30`。两端画布采样均为 `#0A0A0A`。iPad mini 实拍的默认与分组填充为 `#151515`，固定 shadcn 对照为 `#141414`。禁用触发器两端均为 `#0F0F0F`。 [原生截图](https://github.com/csdog/compose-foundation/actions/runs/46616864639/artifacts/15475470120) · [shadcn 对照](https://github.com/csdog/shadcn-baselines/tree/3369d6e3dfaee687b5e4a130fa3a05a6dd1ee1ce/select) | 保留 `input.opacity(0.3)`，让主题颜色与实际背景继续参与合成。默认与分组的一灰阶差采用与 Popover 相同的处理决定。 |
| Tabs 默认态，Nova 横向轨道 | 上游 Nova 默认轨道为 32 CSS px，标签用 `text-sm`。iPhone 17 Pro（iOS 26.2）默认字号下，加入字号缩放和最小触控宽度前后的 Home / Disabled 浅色和深色截图逐像素一致。 [上游样式](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/styles/style-nova.css) | SwiftUI 让默认 14 pt 文字按 Dynamic Type 缩放，轨道随标签增高。标签背景外的触控区域至少为 44 × 44 pt。 |
| Tabs 默认态，深色 Nova 选中填充 | 将 `input` 的 15% 白色乘以 0.3 后叠在 `#262626` 轨道上。选中填充内部 `(34, 32)` 在 shadcn 参考图中为 `#2f2f2f`，在 iPhone 17 Pro（iOS 26.2）中为 `#303030`。 [shadcn 参考图](https://github.com/csdog/shadcn-baselines/blob/3d48a3317291a3d33ae3102542b3120973aad043/tabs/tabs-default-initial-dark.png) | SwiftUI 继续用 `input.opacity(0.3)`，让自定义 `input` 和轨道配色参与合成。接受渲染的一灰阶差。 |
| Button 与 Tabs 默认态，浅色 Nova 前景 | shadcn 参考图的文字实心像素可见 `#000000`。SwiftUI 使用默认前景 token `#0a0a0a`，iPhone 17 Pro 实拍的 Button 箭头内部可采到同一色值。字形像素另受各平台抗锯齿影响。 [Button 参考图](https://github.com/csdog/shadcn-baselines/blob/3d48a3317291a3d33ae3102542b3120973aad043/button/button-variants-initial-light.png) · [Tabs 参考图](https://github.com/csdog/shadcn-baselines/blob/3d48a3317291a3d33ae3102542b3120973aad043/tabs/tabs-default-initial-light.png) | 浅色截图使用默认 Nova 配色，保留前景 token 的差异。 |
| FieldSet 地址字段及 Field 深色输入背景 | iPhone 首次 Review 的地址字段边框顶端在 y=119 / 210 pt，shadcn 同一裁剪区域约为 y=112 / 192 CSS px。SwiftUI Input 保留 44 pt 布局高度，Nova 把 32 pt 描边居中。深色两端画布均为 `#0A0A0A`，填充分别为 `#151515` 与 `#141414`。 | 保留 Input 的 44 pt 操作区和 `input.opacity(0.3)`。按上游语义修正说明行盒、垂直倒数第二说明的间距及相邻 legend 的净间隔。复拍 Field 四种用例的深浅色，继续核对差异来源。 [图片 Review](https://github.com/csdog/compose-foundation/actions/runs/47206931240/artifacts/15776042985) · [Nova 样式](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/styles/style-nova.css#L619-L653) |

新增记录时标明组件和状态、固定的参考来源、同一采样区域的实测值、已确认的原因和处理决定。复核时只在证据支持的范围内确认差异。
