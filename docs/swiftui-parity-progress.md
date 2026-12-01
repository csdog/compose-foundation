# SwiftUI 与 shadcn 对齐进度

更新于 2026-11-30。目标、验收标准和平台渲染差异见[对齐计划](swiftui-parity-plan.md)。完整的 registry 清单及组件层面的历史证据见[逐项审计](swiftui-parity-audit.md)。下表记录当前工作项，专项通过只覆盖对应的环境、用例和提交。

| 工作项 | 当前证据 | 待验收或交付 |
| --- | --- | --- |
| SwiftUI 与 Compose 命名 | 对应的 SwiftUI 根组件提供同名入口。Sheet 焦点验收使用 `Sheet`，焦点和激活由同一个原生按钮处理。`Shadcn.Marker` 与 MapKit 的名字可以同时使用。旧 API 继续可用。 | macOS Swift Package 编译和 Apple SDK 的 MapKit 共存检查已通过。iPhone 首次专项停在冷启动 Dialog，尚未执行 Sheet。复验通过 SheetTrigger 点击开启和 Done 点击关闭。Sheet 和 Dialog 分别由触控打开、Return 关闭，焦点状态回到对应触发器。两者都未能在焦点归还后用 Space 重开，冷启动 Dialog 的 Tab 和 Space 也未打开。 [首次专项](https://github.com/csdog/compose-foundation/actions/runs/46600625571) · [复验](https://github.com/csdog/compose-foundation/actions/runs/46602090200) · [按键路由追踪](https://github.com/csdog/compose-foundation/actions/runs/46607772678) Chart 使用不同的组合结构，和其他待补 slot 一起随各组件验收。 |
| SwiftUI Button 动态字号 | iPhone 17 Pro（iOS 26.2）验证四种文字尺寸在默认字号下保持原始字宽，并在 `xLarge`、`xxLarge` 和最大辅助功能字号下放大。固定宽度的标签还验证了横向内边距在 `xLarge` 随之增大。iOS 审计应用每次采集 Button 时会执行该回归。 [PR #77](https://github.com/csdog/compose-foundation/pull/77) | 审核字号缩放变更。 |
| Nova Button / Tabs 初始态 | iPhone 17 Pro（iOS 26.2）使用默认配色重拍两轮，每轮四张深浅色截图，两轮逐文件一致。macOS 排版测试确认祖先 `.font` 不覆盖主题或尺寸设置。色差取样见对齐计划，本地证据位于 `build/shadcn-audit/pr7-review/`。 [PR #7](https://github.com/csdog/compose-foundation/pull/7) | 审核本轮截图并确认发布基准。 |
| Nova Tabs 动态字号和触控 | iPhone 17 Pro（iOS 26.2）本地 UI 测试验证两个相邻单字标签的 44 × 44 pt 触控区域、边缘点击、禁用项及最大辅助功能字号。原生审计应用用系统字号采集深浅色，默认字号与该次修复前逐像素一致。日志和截图位于 `build/shadcn-audit/nova-tabs/`。 [修复提交](https://github.com/csdog/compose-foundation/commit/a250a6489d33534f32717214377b2fb1568af266) · [Component parity](https://github.com/csdog/compose-foundation/actions/runs/46321247275) | VoiceOver 待验。 |
| Popover、Button / Tabs、Alert / Card 的深色描边 | 已移除默认页的固定 `#141414`，恢复 `input.opacity(0.3)`。一灰阶的跨平台差异已记入计划。 [Popover #6](https://github.com/csdog/compose-foundation/pull/6) · [Button / Tabs #7](https://github.com/csdog/compose-foundation/pull/7) · [Alert / Card #20](https://github.com/csdog/compose-foundation/pull/20) | 新提交的 PR 检查已触发。确认 SwiftUI Popover 专项日常回归与已发布 iOS 基准的结果。 [专项运行](https://github.com/csdog/compose-foundation/actions/runs/46134149600) |
| Calendar 键盘焦点 | iPad 普通键盘模式通过跨月焦点移动，Return 才提交选择。开启完全键盘访问后，对照按钮可激活，Calendar 日期选择未变化。 [PR #59](https://github.com/csdog/compose-foundation/pull/59) · [最近一次 iPad 诊断](https://github.com/csdog/compose-foundation/actions/runs/46131727819/job/140938193627) | 继续定位完全键盘访问下的日期激活，验证实际 VoiceOver。 |
| Toggle Group | iPad 键盘和触控通过横向 LTR、横向 RTL 和纵向用例。iPhone 六张深浅色实拍与复拍一致。 [PR #64](https://github.com/csdog/compose-foundation/pull/64) · [专项运行](https://github.com/csdog/compose-foundation/actions/runs/46127910706) | 沿用专项结果作为审核证据。实际 VoiceOver 待验。 |
| Resizable | macOS 拖动、方向键和禁用回归通过。iPhone 重新定位后通过横向 LTR、RTL、纵向拖动和禁用用例，截图采集通过。 [PR #66](https://github.com/csdog/compose-foundation/pull/66) · [macOS 日志](https://github.com/csdog/compose-foundation/actions/runs/46127853397/job/140926387148) | 保留专项结果供 PR 审核。 [iPhone 交互截图](https://github.com/csdog/compose-foundation/actions/runs/46131914196/artifacts/15257838597) |
| Progress | 六张 iPhone 实拍与复拍一致，已验证英文与阿拉伯语的填充方向。macOS 包构建和通用焦点规则通过。 [PR #71](https://github.com/csdog/compose-foundation/pull/71) · [专项运行](https://github.com/csdog/compose-foundation/actions/runs/46129844621) | 验证进度变化过程和实际 VoiceOver。 |
| Chart | 横轴、图例和图内选中提示已提交草稿。二月提示牌的两张 shadcn 深浅色参考图已复拍并提审。 [横轴 #73](https://github.com/csdog/compose-foundation/pull/73) · [图例 #74](https://github.com/csdog/compose-foundation/pull/74) · [提示牌 #75](https://github.com/csdog/compose-foundation/pull/75) · [参考图 PR](https://github.com/csdog/shadcn-baselines/pull/5) | 横轴和图例的 iOS 运行在审计应用的颜色初始化处编译失败。待修复后验证触控、无障碍摘要和深浅色实拍。参考图审核合入后再更新父仓库子模块指针。 [图例编译日志](https://github.com/csdog/compose-foundation/actions/runs/46131611805/job/140937867718) [最新提示牌 Review](https://github.com/csdog/compose-foundation/actions/runs/46132590909) |

更新进度时记录状态、验证范围、对应的源码提交或 PR，以及 Actions 日志或产物链接。若 Review 产物过期，链接仍可指向运行，重要结论和复现条件保留在逐项审计里。

## SwiftUI 动画

基准仓库已有浅色 Sheet 开启帧。草稿 #61 的采集成功，离线复现 160、320、480 ms 关键帧比对失败，旧工具报告候选和基准稳定时间为 704 ms 和 560 ms。按录屏原始呈现时间戳纠正候选触发时间后，320 和 480 ms 的差异消失，候选稳定时间变成 624 ms，160 ms 的差异仍能复现。两次采集的 Sheet 产品源码一致，参考录屏在触发后的前 95 ms 没有中间采样。 [固定 iOS 动画帧](https://github.com/csdog/compose-foundation-baselines/tree/2a915c196e0bf69ab65c00f736c96e3727655210/animations/swiftui-ios/sheet-open) · [草稿 #61](https://github.com/csdog/compose-foundation/pull/61) · [比对运行](https://github.com/csdog/compose-foundation/actions/runs/46149775654/job/140993718028)

在同一台预热的 iPhone 17 Pro（iOS 26.2）复拍了 `main` 的系统 Sheet。裁掉诊断标记和状态栏后，两次开头及结尾截图各自逐像素一致。第一段在同一帧首次拍到触发标记与已移动的面板，前一帧相隔 220 ms。第二段首次拍到面板边缘是在标记后 70 ms，中间没有其他帧。两段都保留了原始呈现时间，现有采样只能确定运动出现的区间。 [双次录屏](https://github.com/csdog/compose-foundation/actions/runs/46415896974/artifacts/15376404833)

下一轮采集需记录跨触发帧的采样间隔，并分别测量启动和过渡时长。再补关闭、反向和减少动态效果。 [动画对齐计划](swiftui-parity-plan.md#swiftui-动画对齐)
