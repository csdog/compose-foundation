# SwiftUI 与 Compose 组件逐项核对

核对基准是本仓库 `/r/registry.json` 的 69 个条目，以及 `shadcn/shared` 中对应的 Compose 实现。三份 registry 使用相同的条目名。下表记录 SwiftUI 源码具有的行为，以及与 Compose 版有实质区别的能力。Apple 原生控件的样式、键盘行为和系统弹层适配由运行系统决定。

本轮使用 shadcn CLI 4.23.0 从本地 HTTP 安装三个目录各自的全部条目，并核对各目录的名称和安装文件。已安装的 Swift Package 通过 macOS 构建，并逐项通过 iOS 14 模拟器目标类型检查。历史审计曾在 macOS 和 iPhone 17 Pro 模拟器上各渲染 69 个条目的深浅两种外观。当前截图验收使用 iOS。Create 与 CodeBlock 组合快照在 iPhone 17 Pro／iOS 26.2 采齐 138 张深浅色截图，同产品快照的 69 项独立安装通过 Apple SDK 的 iOS 14／macOS 11 部署目标类型检查。 [当前 iOS 原图](https://github.com/csdog/compose-foundation/actions/runs/47452985696/artifacts/15903971930) · [Apple SDK 日志](https://github.com/csdog/compose-foundation/actions/runs/47451800384/job/145455189421)

在 Pixel 模拟器上打开成品 APK 的安装页，确认 Jetpack Compose 和 SwiftUI 命令可见。验证了状态栏在深浅色下的前景与背景，以及键盘打开时文档搜索输入框仍保持可见和焦点。

Web 兼容分发在 Chromium 的 Wasm 路径和 JS 回退路径均显示原生安装选项。实际点击复制按钮核对了两端命令。Date Picker 的 Copy Page 同时包含 Calendar 和 Popover。两项 JVM 文档回归测试通过。

## 当前候选的原生交互复核

下列结果绑定到对应的候选或审计夹具与 Apple 运行记录。辅助功能中的可见焦点和控件树单独记录，VoiceOver 操作与朗读仍按对齐计划验收。

| 条目 | 原生结果 | 待核对 |
| --- | --- | --- |
| accordion | macOS 实测连续开合、过程中反转及受控值。正常动效中，下方 AppKit 视图开合各有 12 个实测位置。减少动态效果时仅观察到两端。 [原始帧采样](https://github.com/csdog/compose-foundation/actions/runs/47282512556/artifacts/15816408674) | 当前基准 Review 和 iOS 原生触控。 |
| collapsible | 同一产品源码在 macOS 验证原生触发器、自定义内容、受控改值、禁用以及收起后的点击隔离。 [原生用例](https://github.com/csdog/compose-foundation/actions/runs/47267863902/job/144822866088) | #107 当前 iOS 截图和原生触控。 |
| alert | iPad 普通与破坏性变体的四张深浅色截图与复拍逐字节一致，各有固定 shadcn 对照及差异图。 [Review](https://github.com/csdog/compose-foundation/actions/runs/47272244423/artifacts/15817221509) | 当前产品的触控及 VoiceOver 行为。 |
| card | #99 与 #109 的合并快照在 iPhone 采集默认和小型 Card 四张深浅色图，实拍、复拍、候选逐字节相同。小型两图匹配已发布基准。 [合并 Review](https://github.com/csdog/compose-foundation/actions/runs/47451378242/artifacts/15902918237) | 默认两张候选待审核；登录卡片的可编辑和可激活内容需单独验收。 |
| sheet | macOS 验证否决与单次关闭、首次 Space 激活以及 Escape 归焦。#105 `d761ed09` 在 iPhone 17 Pro 模拟器验证先否决关闭、随后关闭且只回调一次，以及从原触发器复开。 [macOS](https://github.com/csdog/compose-foundation/actions/runs/47279798268/artifacts/15815856840) · [iPhone](https://github.com/csdog/compose-foundation/actions/runs/47362930488) | 边缘 Sheet 在 iPad 上的关闭后首枚 Space 与真机 VoiceOver。 |
| radio-group | macOS 真实方向键在 LTR／RTL 验证选中、跳过禁用项和 Tab 离开。iPhone 的默认、紧凑和首项禁用三态在深浅色下共六对，复拍逐字节相同。 [AppKit 键盘](https://github.com/csdog/compose-foundation/actions/runs/47269822324/artifacts/15810952279) · [iOS Review](https://github.com/csdog/compose-foundation/actions/runs/47272244423/artifacts/15818005319) | 当前 iOS 硬件键盘、触控和 VoiceOver。 |
| resizable | macOS 原生通过水平 LTR、水平 RTL、竖直三个键盘和分隔线拖动用例，含位置边界。 [原始记录](https://github.com/csdog/compose-foundation/actions/runs/47277265406/artifacts/15816122981) | 当前源码的 iOS 真拖动。 |
| sidebar | macOS 验证了逻辑起止边、宽窄窗口、LTR／RTL、受控开关与快捷键，共八组。 [原始记录](https://github.com/csdog/compose-foundation/actions/runs/47277265406/artifacts/15816122981) | 紧凑弹层后台键盘隔离、归焦和 iOS 真触控。 |
| breadcrumb | macOS 的祖先链接实际激活，路径分隔符和当前页保持不可操作。 [原始记录](https://github.com/csdog/compose-foundation/actions/runs/47277265406/artifacts/15816122981) | iOS 当前省略菜单的触控和截图。 |
| carousel | iPhone 模拟器真实记录首拖与多触点。WDA 产生了额外触点，首拖松手后 518.63 ms 才收到主触点，要求为至多 100 ms。录像缺中间阶段，双触点结果待验。 [触点和录屏](https://github.com/csdog/compose-foundation/actions/runs/47279861366/artifacts/15816194529) | 同一 UIKit 原始记录先校准输入时序，再验收主触点保留及释放后的吸附。 |
| calendar | macOS 原生月份、年份菜单通过键盘打开、选择与 Escape。LTR 缩窗后 Next 失焦，Space 未翻月；RTL 最新夹具在缩窗前未遍历到 Next。同宿主普通 SwiftUI 按钮也在缩窗后失焦。 [原生菜单](https://github.com/csdog/compose-foundation/actions/runs/47388538735/artifacts/15878743471) · [同宿主对照](https://github.com/csdog/compose-foundation/actions/runs/47409756826/artifacts/15882523343) | macOS AppKit Next 候选的缩窗与放宽归焦、iOS 交互复验。 |
| combobox | 与 main `e9dd260a` 的产品源码一致。iPad mini 点按打开分组，保存深浅色的初始和展开截图，展开状态在采图前后均由无障碍树确认。 [iPad 分组](https://github.com/csdog/compose-foundation/actions/runs/47382213098/artifacts/15878840744) | 真机 VoiceOver 的组标题、选择和标签移除。 |
| select | 与 main `e9dd260a` 的产品源码一致。iPad mini 点按打开分组并核对深浅色，展开状态在采图前后均由无障碍树确认。 [iPad 分组](https://github.com/csdog/compose-foundation/actions/runs/47382213098/artifacts/15878840744) | 真机 VoiceOver 的组标题、当前值与激活。 |
| context-menu | `6c371db4` 通过 iPhone 模拟器空白描边区域长按、禁用项无回调、子菜单激活与外点关闭。 [原始记录](https://github.com/csdog/compose-foundation/actions/runs/47395917543/artifacts/15881105946) | 对照普通 SwiftUI 控件的 UIKit 视图层级诊断；真机 VoiceOver。 |
| dropdown-menu | `6c371db4` 通过 iPhone 模拟器点按、禁用项无回调、子菜单及外点关闭。 [原始记录](https://github.com/csdog/compose-foundation/actions/runs/47395917543/artifacts/15881105946) | 对照普通 SwiftUI 控件的 UIKit 视图层级诊断；真机 VoiceOver。 |
| command | `6c371db4` 的内联候选通过搜索、方向键跨组并跳过禁用项、触控激活、加载和空结果下的页脚，以及搜索持焦时的快捷键。 [原始记录](https://github.com/csdog/compose-foundation/actions/runs/47395917543/artifacts/15881105946) | Command Dialog 归焦及真机 VoiceOver 独立验收。 |
| textarea | `6c371db4` 在 iPhone 模拟器通过聚焦、多行输入绑定、禁用不写入与 RTL 编辑。 [原始记录](https://github.com/csdog/compose-foundation/actions/runs/47395917543/artifacts/15881105946) | 新候选的真机 VoiceOver 与 iOS 深浅色 Review。 |
| switch | #112 `3c589f8a` 对应的 AppKit 复验中，Space 切换一次，禁用时不写入。Tab 离开后，重新启用可用 Shift-Tab 归焦并再次切换。 [键盘记录](https://github.com/csdog/compose-foundation/actions/runs/47390389197/artifacts/15877673170) | iOS 触控与真机 VoiceOver。 |
| table | #112 `3c589f8a` 对应的 AppKit 复验覆盖 LTR／RTL 分隔线、页脚与列对齐、长短标题及缩窗后的滚轮往返。 [原始测量](https://github.com/csdog/compose-foundation/actions/runs/47390389197/artifacts/15877943024) | 行内菜单、排序后激活及真实辅助技术遍历。 |
| tooltip | `f72a1565` 在 iPhone 17 Pro 模拟器通过短按保持关闭、长按后自动关闭及禁用长按保持关闭。 [原始记录](https://github.com/csdog/compose-foundation/actions/runs/47382213098/artifacts/15877848879) | 真机 VoiceOver 和完整动画时间轴。 |

## shadcn 视觉对齐范围

SwiftUI registry 当前有 69 个条目。基准仓库为其中 63 个条目提供 shadcn 截图。chip、emoji-text、icon、stepper、text、theme 缺少直接参考截图，现有原生样例继续用各自功能验收。各条目的视觉审核按变体、状态和主题记录。[shadcn 基准索引](https://github.com/csdog/compose-foundation-baselines/blob/b19fcbf62f182422a5f26d7b8ce3dd8006695858/shadcn/Index.md)

日常 iOS 截图的采集范围由当前分支的 [Actions 采集配置](../shadcn/validation/plan.json) 决定。主线 `e9dd260a` 选择 Accordion、Alert、Button、Card、Collapsible、Message Scroller、Popover、Progress 和 Tabs，共 9 个条目。#109 `5885bd3b` 另有 Input 和 Radio Group，共 11 个条目。#115 `91bca584` 另有 Chip、Code Block、Emoji Text、Icon、Marker、Questionnaire、Stepper 和 Text，共 17 个条目。运行以下命令可核对 69 项各有一行审计记录，并列出所检出提交的截图范围。 [主线配置](https://github.com/csdog/compose-foundation/blob/e9dd260a/shadcn/validation/plan.json) · [#115 单次回归](https://github.com/csdog/compose-foundation/actions/runs/47381069577/job/145209398600)

```sh
python3 scripts/verify_swiftui_parity_audit.py --show-ios-ci-scope
```

### Tabs 和 Button 初始态

Button 的文字尺寸由 `Size` 设定基准字号，再随 Dynamic Type 缩放。省略尺寸时走主题字体，Sera 使用 caption / semibold。Nova Tabs 的组件字号也随 Dynamic Type 缩放。祖先的 `.font` 不会改变 Button 或 Tabs 的主题排版。截图使用默认 Nova 配色和组件实际的 SwiftUI 字体，Web 侧保留 Geist。


- Tabs 使用 `tabs-disabled.tsx`。Home 为选中项，Disabled 保持禁用，方向键仍跳过禁用项。Web 的 Disabled 焦点环示例与这一规则不同，后续键盘视觉对照使用可聚焦项。
- Button 使用现有 `button-variants-initial` 参考，覆盖描边文字按钮和向上箭头图标按钮。两个控件均保留 44 pt 高的点按范围，图标按钮的宽度也至少为 44 pt。
- 比对使用 402 × 520 共用画布，每个用例分别采集浅色和深色。

iPhone 17 Pro（iOS 26.2）使用默认配色复拍两轮，每轮四张原图，两轮逐文件一致。禁用标签以半透明绘制，模拟器验证了禁用项不会切换面板。深色 Tabs 用 `input.opacity(0.3)` 合成选中填充，浅色沿用默认前景。取样值记录在 [对齐计划](swiftui-parity-plan.md)。macOS 排版检查通过，确认主题字体、显式按钮尺寸及标签自己的字体均按预期生效。

### Badge 和 Separator 初始态

Badge 对照官方 Nova 示例的 Badge、Secondary、Destructive、Outline 整行。Separator 对照标题、分隔线和下方正文。iOS 采集计划从上游原图分别以 x=159、x=6 裁取 402 × 520 区域，完整保留所有可见内容。

较早的 Geist 和调色板覆盖用例在 iPhone 17 Pro（iOS 26.2）对深浅色各拍两遍，四个用例均可复拍。当前用例使用默认 Nova 配色和原生字体。Badge 从 12 pt / medium 起按 Dynamic Type 缩放，macOS 排版回归检查祖先字号和标签自己的字体。默认 Nova 的 Badge 和 Separator 深浅色四张实拍已复拍一致。macOS 排版回归确认 Badge 组件字号不会被祖先字体覆盖，并保留标签显式字体。 [iOS 复拍](https://github.com/csdog/compose-foundation/actions/runs/46393385036/job/141761281483) · [macOS 排版](https://github.com/csdog/compose-foundation/actions/runs/46394588148/job/141783562307)

### Kbd、Skeleton 和 Spinner 初始态

Kbd 覆盖四个修饰键与 Ctrl + B 两行。Skeleton 覆盖头像和两条文本占位。Spinner 覆盖静止帧以及完整的支付状态行。上一轮 Review 在 iPhone 17 Pro（iOS 26.2）的 402 × 520 共用画布各采集两轮浅色和深色，六张新图逐张一致。macOS Swift Package 构建通过。[上一轮 Review 报告](https://github.com/csdog/compose-foundation/actions/runs/45998642997/artifacts/15197407696)

Nova Kbd 按组件定义使用可缩放的 12 pt medium 字体，截图直接使用 SwiftUI 排版和默认浅色前景。Kbd、Skeleton 和支付行使用 `muted` 对应的背景算法，自定义配色可单独覆盖该表面。Kbd 和 Skeleton 分别将主题圆角乘以 `rounded-sm` 的 0.6 和 `rounded-md` 的 0.8。`MacStatusControlsAudit.swift` 验证祖先字体、自定义 `muted` 对 Nova 和旧样式的影响、自定义主题圆角，以及 Spinner 静止帧。 [Nova 样式](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/styles/style-nova.css) · [圆角 token](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/app/globals.css#L50-L51)

当前修订的深浅色需重新 Review。Spinner 还需在模拟器和适用的 macOS 中确认重复切换页面后仍旋转，切换减少动态效果后静止，并通过实际 VoiceOver 核对不定进度角色和标签。iOS 14 和 macOS 11 使用同一外观的自定义进度样式，需单独记录兼容路径的结果。

### Progress 默认示例

官方示例在 500 ms 后从 13% 更新到 66%，归档参考图为更新后的状态。SwiftUI Nova 对照完整的 403.2 pt 宽进度条，在 iPhone 17 Pro Max（iOS 26.2）用 440 × 520 共用画布采集。上一轮深浅色各拍两遍，PNG 逐字节一致。原有 38 张 iPhone 17 Pro 截图与上一轮逐字节一致，macOS Swift Package 构建通过。 [上一轮 Review 报告](https://github.com/csdog/compose-foundation/actions/runs/46000170133/artifacts/15198731356)

Nova 轨道使用 `muted`，填充使用 `primary`。iOS 截图直接使用默认 Nova 配色。现有调用方式、非 Nova 颜色和减少动态效果设置保留。当前修订的深浅色截图、自定义配色、进度变化过程及 RTL 待验收。 [上游 Nova 样式](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/styles/style-nova.css#L946-L957)

### Switch 关闭、开启和禁用态

对照 Nova 的 `switch-demo.tsx` 和 `switch-disabled.tsx`，每张图保留完整轨道、滑块及标签。最终在 iPhone 17 Pro（iOS 26.2）以 402 × 520 画布采集，浅色和深色各三个用例，六张 PNG 与各自复拍逐字节一致。禁用轨道采样点与上游相差一个灰阶，滑块中心采样值一致。字体光栅化与控件轮廓仍有细微像素差异。[最终 Switch Review](https://github.com/csdog/compose-foundation/actions/runs/46006892307/artifacts/15202264774)

上游 Switch 在禁用时使用 `data-disabled:opacity-50`。iOS 26.2 复拍中，禁用按钮依赖原生 SwiftUI 降低不透明度，深色滑块中心与上游同为 `#828282`。此前叠加显式 `.opacity(0.5)` 的实拍取样为 `#4b4b4b`。iOS 14 和 macOS 11 的禁用外观仍待实机复验。 [上游 Switch](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/bases/base/ui/switch.tsx) · [早期 Review](https://github.com/csdog/compose-foundation/actions/runs/46005110796) · [取消显式透明度后的 Review](https://github.com/csdog/compose-foundation/actions/runs/46006892307)

iOS 验收应用新增同一 Switch 的启用、禁用、再启用检查，与原生 Plain Button 比较轨道颜色。新增检查待当前提交的模拟器运行确认。 [禁用透明度审查](https://github.com/csdog/compose-foundation/pull/11#discussion_r4752907090)

整批 Review 中，原有的 40 张实拍与上一轮逐字节一致。修订禁用态后的四张开启和关闭截图也与整批 Review 一致。最终 macOS Swift Package 构建和 Tabs 导航回归通过。实际触控、硬件键盘、VoiceOver、RTL 和动效仍待单独验收。[整批 Review](https://github.com/csdog/compose-foundation/actions/runs/46005110796) · [最终验证](https://github.com/csdog/compose-foundation/actions/runs/46006892307)

### Checkbox 默认、勾选、基础和禁用态

Nova 的完整四行示例保留两段说明和通知卡片。首项勾选前后只有该选框区域改变。另拍单独的基础和禁用示例。默认示例裁切 shadcn 参考图时以 x=12 开始，独立示例以 x=159 开始，均完整保留内容。

上一轮在 iPhone 17 Pro（iOS 26.2）上以 402 × 520 画布复拍深浅色八张 PNG，逐字节一致。原有 46 张图也与前一轮一致。两端文字光栅化和控件边缘仍有细微差异。macOS Swift Package 构建、Tabs 导航回归和 Checkbox 三态转换断言通过。 [上一轮 Review 报告](https://github.com/csdog/compose-foundation/actions/runs/46009522214/artifacts/15202868116)

当前截图使用默认 Nova 配色。深色未选中填充沿用 `input.opacity(0.3)`，选中和部分选中使用 `primary`。当前提交的深浅色截图、部分选中态视觉、触控、硬件键盘和实际 VoiceOver 待验收。

### Radio Group 选中和禁用态

对照 Nova 的 `radio-group-demo.tsx` 和 `radio-group-disabled.tsx`。三组完整用例覆盖 Comfortable 选中、Compact 选中及首项禁用。iOS 默认样例的选项中心相隔 46 pt，上游为 24 CSS px。该差异来自 44 pt 最小行高与 2 pt 行间距。禁用示例的标签间距也有差异。

上一轮在 iPhone 17 Pro（iOS 26.2）采集深浅色共六张截图，复拍逐字节一致。切换 Comfortable 和 Compact 的预设选择只改变第二、第三项的圆形控件区域，原有 54 张截图与前一轮逐字节一致。macOS Swift Package 构建和 Tabs 导航回归通过。 [上一轮 Review 报告](https://github.com/csdog/compose-foundation/actions/runs/46011436975/artifacts/15204561793)

当前截图使用默认 Nova 配色。深色未选中填充沿用 `input.opacity(0.3)`，选中圆形控件和圆点分别使用 `primary` 和 `primaryForeground`。当前提交的深浅色截图、方向键导航、触控和实际 VoiceOver 待验收。

### Nova 禁用指示器合成

iPhone 17 Pro（iOS 26.2）对照确认，单项和父级禁用下，Checkbox 已选中、Checkbox 部分选中和 Radio 选中都以整个指示器为一层应用原生淡化。旧实现的标记匹配分层参照 `[128, 63, 64]`。新版六组均匹配整体参照 `[128, 127, 0]`，启用前后保持相同。同期六张 Switch 截图复拍逐字节一致。 [原生结果与截图](https://github.com/csdog/compose-foundation/actions/runs/47024528748/artifacts/15680478227)

使用已安装的 SwiftUI 审计应用，启动参数传 `--disabled-indicator-compositing`。结果位于应用容器的 `Documents/ParityAudit/result.txt`，四个状态的 PNG 保存到其下的 `disabled-indicator-compositing/` 子目录。

### Input 和 Textarea 初始态

Input 覆盖完整的 API Key 字段和独立输入框。API Key 示例使用系统 SecureField。Textarea 覆盖独立编辑器和含标题说明的编辑器。iPad mini（A17 Pro，iPadOS 26.2）使用 720 × 520 画布，完整保留 672 pt 宽的输入框及边框。输入与占位文字为 16 pt，外部标签和说明为 14 pt。

上一轮深浅色共八张新图，复拍逐字节一致。原有 60 张 iPhone 图也与前一轮一致。浅色占位文字的可见边界与参考图最多差 1 px。Textarea 使用原生滚动编辑器，上游网页有拖拽调整尺寸的手柄。macOS Swift Package 构建和 Tabs 导航回归通过。 [上一轮 Review 报告](https://github.com/csdog/compose-foundation/actions/runs/46016882459/artifacts/15207916190)

Nova 在 iOS 16、macOS 13 起使用同一种原生文字布局绘制占位与输入内容，占位层位于可编辑区域和光标下方。较低版本和其他预设保留原生背景与原占位路径。iOS 用例增加默认字号、辅助功能字号和调用方字体的文字位置检查，待当前提交运行。 [PR #14](https://github.com/csdog/compose-foundation/pull/14)

当前截图使用默认 Nova 配色。Input 占位文字限制在单行，沿用上游单行输入框的行为。当前提交的深浅色截图、窄屏下的长占位文字、实际输入、安全遮蔽、错误和焦点态及 VoiceOver 待验收。 [上游 Input 源码](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/bases/base/ui/input.tsx)

### Input OTP 初始与禁用态

Nova 示例覆盖六位填满、四位空白及三加三禁用。每张图保留完整格组、数字和适用的分隔符。单个验证码绑定负责原生输入，同组使用 32 pt 高的连续格。使用 `groupBreaks: [3]` 在第四格前加入分隔符。本地 Swift 断言通过，覆盖重复和越界位置、分组排序、非数字过滤、Unicode 数字归一化和长度截断。

iPhone 17 Pro（iOS 26.2）使用 402 × 520 画布采集深浅色六张新图，复拍逐字节一致，原有 68 张图与上一轮逐字节一致。整体可见边界与参考最多相差 2 px。macOS Swift Package 构建和 Tabs 导航回归通过。实际输入、粘贴、系统自动填充、焦点态和 VoiceOver 待单独验收。[完整 Review 报告](https://github.com/csdog/compose-foundation/actions/runs/46019689625/artifacts/15209185259)

后续字母数字模式的 iOS 26.2 XCTest 沿用相同的 Nova 格组、原生字段和命中区域结构，实际在无障碍树中找到 `Verification code` 输入框，点击后键入 `Ab-3 Z9x0`，并确认绑定收到 `Ab3Z9x`。渲染格组自身禁用命中及无障碍曝光，原生输入框在格组之后作为背景附加。该结果覆盖三加三分组的字母数字模式。旧系统和实际 VoiceOver 仍待专项运行。 [审查意见](https://github.com/csdog/compose-foundation/pull/15#discussion_r4721051124) · [iPhone XCTest 日志](https://github.com/csdog/compose-foundation/actions/runs/46130067740/job/140933103602)

复验数字模式时，按[静态截图构建步骤](shadcn-component-sop.md#swiftui-静态截图)从当前提交安装原生审计应用，再连接该模拟器的 idb companion。脚本分别启动空白三加三示例，检查只有一个具名输入框，点击控件左右两端后键入 `12-34567`，并确认绑定值为 `123456`。无障碍证据覆盖具名字段的可见性和可操作性，VoiceOver 朗读、粘贴和系统自动填充另行验收。

组边框在格内焦点环下方绘制。数字模式脚本用 Pillow 检查真实触控前后的截图，验证失焦时没有焦点环、激活首格及末格时上下边线均可见。原生 iPhone 专项提交 `d20726f6` 使用相同的 Input OTP 源码与审计应用，通过了两组触摸输入、失焦及首尾焦点环检查。 [审查意见](https://github.com/csdog/compose-foundation/pull/15#discussion_r4738264132) · [专项日志](https://github.com/csdog/compose-foundation/actions/runs/46806480941/job/143205692220)

```sh
python3 shadcn/iosApp/validation/verify_input_otp.py --device "$ios_device" --companion "$idb_companion"
```

### Slider 默认、步进、禁用和 RTL

Nova 单值 Slider 的完整 320 pt 轨道对照 75、76、禁用 50 和 RTL 75。轨道高 4 pt，滑块直径 12 pt，控件交互区域高 44 pt。shadcn 参考图从 x=159 裁成 402 × 520，完整保留轨道和滑块。

iPhone 17 Pro（iOS 26.2）上一轮采集深浅色八张图，复拍逐字节一致。原有 74 张图与前一轮逐字节一致。75 到 76 的滑块移动实测为 3 pt。RTL 轨道从右向左填充。上游 RTL 参考的滑块中心位于填充起点左侧约 12 CSS px，SwiftUI 的滑块中心与填充起点重合。当前示例使用默认 Nova 的 `primary`，四个用例的深浅色复拍待验。 [上一轮 Review 报告](https://github.com/csdog/compose-foundation/actions/runs/46022866497/artifacts/15212334824)

macOS 窗口通过 AppKit 事件验证两种方向的点击、按住拖动、四个方向键、Home/End 和禁用阻止绑定写入。数值断言覆盖范围夹取、步长取整和极小步长。iOS 实际触控、硬件键盘和 VoiceOver 待单独验收。[macOS 回归日志](https://github.com/csdog/compose-foundation/actions/runs/46022866497/job/140588878349)

Nova 键盘移动先将当前值对齐到从最小值开始的步进格，再应用方向和范围夹取。范围 0–10、步长 3 时，调用方将绑定设为 7 后按上箭头得到 9。End 仍到 10，下一次按下箭头得到 6，与使用同一范围的 Base UI 一致。AppKit 回归新增这两条路径，当前提交的原生复跑待验。 [Base UI 键盘逻辑](https://github.com/mui/base-ui/blob/v1.6.0/packages/react/src/slider/thumb/SliderThumb.tsx#L377-L425) · [审查意见](https://github.com/csdog/compose-foundation/pull/16#discussion_r4721397203)

iOS Nova 分开处理点击和拖动。iOS 18 起，原生手势只在横向为主时开始；iOS 17 在越过移动阈值后按起始方向处理拖动，纵向手势交给外层滚动容器。安装当前提交的审计应用并连接模拟器的 idb companion 后，运行 `python3 shadcn/iosApp/validation/verify_slider_touch.py --device "$ios_device" --companion "$idb_companion"`。脚本覆盖 LTR 和 RTL 的点击与横拖、禁用态，以及从轨道开始纵向滑动时滚动容器移动且绑定无写入。原生复跑待验。 [滚动审查意见](https://github.com/csdog/compose-foundation/pull/16#discussion_r4738039424)

### Toggle 书签和 Toggle Group 格式按钮

Toggle 对照完整描边书签的关闭和选中态。Toggle Group 对照 Bold、Italic、Underline 三个描边按钮，覆盖无选中和 Bold 选中。选中 Bold 后，像素变化局限于该按钮。Nova 的这两组控件保留至少 44 × 44 pt 的操作区域。

iPhone 17 Pro（iOS 26.2）深浅色共八张新图，与复拍逐字节一致。原有 82 张图也与上一轮一致，外边界与 shadcn 参考相差最多 2 px。macOS 窗口通过 AppKit 鼠标事件验证单按钮切换、单选替换、多选保留、最后一项必选及单项和整组禁用。实际 iOS 触控、硬件键盘、VoiceOver 和组内方向键导航仍待验收。[完整 Review 报告](https://github.com/csdog/compose-foundation/actions/runs/46028364880/artifacts/15214950117) · [macOS 回归日志](https://github.com/csdog/compose-foundation/actions/runs/46028364880/job/140605804826)

上游 Toggle 与 Toggle Group 的禁用外观共用 50% 不透明度。后续 iPadOS 26.2 键盘验证运行使用相同的 SwiftUI Toggle 实现。浅色图中，禁用 Italic 的实心字形从启用项的 `#0A0A0A` 淡为 `#848484`，轮廓从 `#E5E5E5` 淡为 `#F2F2F2`，与在白底上一层 50% 透明度的合成结果一致。Nova 沿用系统按钮样式的禁用淡化。该取样覆盖分组的禁用项，已在现有 macOS 回归中加入独立按钮、单项禁用和整组禁用取样，与同一渲染器合成的一层 50% 不透明度对照。候选仍待 Apple runner。 [上游样式](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/bases/base/ui/toggle.tsx#L7-L9) · [审查意见](https://github.com/csdog/compose-foundation/pull/17#discussion_r4721562267) · [iPad 实拍](https://github.com/csdog/compose-foundation/actions/runs/46127910706/artifacts/15258345325)

### Button Group 三种尺寸和纵向布局

SwiftUI 的普通圆角矩形和分组使用的不等半径圆角矩形默认都采用 `.continuous`，分组只改变各角半径。Web CSS 圆角与 SwiftUI 连续曲率的渲染差异仍按平台记录。 [普通圆角矩形](https://developer.apple.com/documentation/swiftui/roundedrectangle/init(cornerradius:style:)) · [不等半径圆角矩形](https://developer.apple.com/documentation/swiftui/unevenroundedrectangle/init(topleadingradius:bottomleadingradius:bottomtrailingradius:toptrailingradius:style:))


对照 Nova 的 `button-group-size.tsx` 和 `button-group-orientation.tsx`。横向图保留 Small、Default、Large 三排共十二个按钮，纵向图保留完整的加减组。相邻按钮共用一道接缝，只有整组的外角保留圆角。SwiftUI 的组内图标按钮宽度至少 44 pt，纵向组每项高 44 pt。上游纵向示例每项为 32 CSS px。

iPhone 17 Pro（iOS 26.2）以 402 × 520 画布采集四张深浅色图，复拍逐字节一致。包含独立 Button 在内的原有 90 张图与上一轮逐字节一致。macOS 窗口回归分别点按横向和纵向接缝两侧，验证只触发对应按钮，且禁用 Next 后 Back 仍可操作。iOS 实际触控、键盘、VoiceOver、RTL 和混合子控件的布局仍待验收。[完整 Review 报告](https://github.com/csdog/compose-foundation/actions/runs/46031332393/artifacts/15214938905) · [macOS 回归日志](https://github.com/csdog/compose-foundation/actions/runs/46031332393/job/140615958625)

### Toggle Group 排列与键盘焦点

默认横排。纵向通过 `orientation` 启用，保留原有多选与空选择策略。组内只占一个 Tab 停靠点。方向键按排列方向循环并跳过禁用项，Home 和 End 移到首尾，按 Space 或 Return 才切换状态。横排左右键随布局方向变化。macOS 专项保留现有鼠标与禁用透明度检查，并补横向 LTR、RTL 及纵向键盘路径。iPhone 截图增加纵向深浅色。可在 Component baselines 用 `update=review`、`platform=swiftui-ios`、`component=toggle-group` 复验 iPad 键盘与触控。当前提交的原生检查和 VoiceOver 待验收。[先前 iPad 验证](https://github.com/csdog/compose-foundation/actions/runs/46127910706/job/140926530635)

## 各条目

| 条目 | SwiftUI 实现与差异 |
| --- | --- |
| accordion | 支持单开或多开、禁用项、绑定展开集合。Compose 另有横向布局和独立组装的触发器、面板。 |
| alert | 标题、说明、图标、操作和 destructive 样式齐备。Compose 可用多个独立 slot 自定义排布。 |
| alert-dialog | 原生确认框支持取消、确认和 destructive 操作。Compose 的自定义面板、媒体、页脚和叠层由系统确认框替代。 |
| aspect-ratio | 固定宽高比、裁剪，非法比例回退到 1:1。窄容器和无界布局的精确测量规则需另行比较。 |
| attachment | 有上传进度、处理、失败和完成状态，并支持移除。缺少 Compose 的尺寸、纵向布局、附件组与预览触发器。 |
| avatar | 支持本地 `Image` 和姓名首字母回退。缺少内建异步 URL 加载、错误状态、徽标和头像组。 |
| badge | 支持 primary、secondary、outline、destructive。缺少 Compose 的 ghost/link 样式与图标位置参数。 |
| breadcrumb | 支持水平路径、链接、当前页和分隔符。缺少可配置分隔符、ellipsis 与自定义页面 slot。 |
| bubble | 支持 incoming、outgoing、muted 内容气泡。缺少气泡组及定位在气泡边缘的 reactions。 |
| button | 六种颜色变体、文字和仅图标 `Size`、禁用、按压反馈和内容 slot。Compose 另有图标位置、焦点环和多种按压动画。 |
| button-group | 支持纵向和横向布局。iOS 18、macOS 15 起，Nova 的 FoundationButtonStyle 子项合并相邻圆角和边框。分隔符、文本项及子项焦点层级仍待对齐。 |
| calendar | 支持本地化单月和连续多月，窄布局纵向排列，宽布局并排。支持日期单选、区间、多选、月份和年份菜单。日期上下限约束菜单和翻页，区间跨月时保留中间日期的选中样式。Compose 另有独立网格 slots。 |
| card | 支持主题背景、边框和内容。Compose 的 header/footer/image/action slots、尺寸与卡片变体需由 SwiftUI 调用方组装。 |
| carousel | 当前页和相邻页随横向拖动连续移动，松手后吸附到当前或相邻页。支持 RTL、前后按钮、页码无障碍调节和减少动态效果。视口高度由当前页决定。Compose 另有纵向模式、部分页宽及 dots API。 |
| chart | 支持柱形、折线、面积、多序列和选点摘要。可选横向网格线和格式化 X 轴，标签会在窄宽度自动抽样。新增两组柱状序列的轴标签截图待验。独立图例和工具提示样式仍待对齐。 |
| checkbox | 支持未选中、已选中和部分选中。部分选中使用减号、独立无障碍值和点按转全选。Nova 使用 16 pt 标记、深色未选中底色和首行文字对齐。Bool ToggleStyle 和 SwiftUI 混合状态均受支持。 |
| chip | 可切换选中状态，支持内容标签和选中语义。缺少 Compose 的独立 chip 样式变体。 |
| code-block | 主线支持横向滚动、语言标签和行号。草稿 #117 增加与 Compose 同名的 `CodeBlockCopyButton`，可放入调用者的操作区。iPhone 原生测试已验证 Unicode 和空白逐字节复制、禁用时保留剪贴板，以及内容替换后的反馈复位。macOS 原生窗口也通过字节复制、内容替换和禁用断言。行状态和独立页脚、操作栏 slot 继续跟踪。 [#117](https://github.com/csdog/compose-foundation/pull/117) · [iPhone 测试](https://github.com/csdog/compose-foundation/actions/runs/47442965300/artifacts/15898689307) · [AppKit 测试](https://github.com/csdog/compose-foundation/actions/runs/47446061582/artifacts/15900536776) |
| collapsible | 原生 DisclosureGroup 与展开绑定。Compose 的自定义 trigger slot、状态联动与展开动画参数未移植。 |
| combobox | 支持搜索、空态、禁用选项、分组、单选和可移除的多选 chips。iOS 模拟器和 macOS 已验证方向键跨组、跳过禁用项、Return 选择、Escape 关闭、多选、移除 chips 和搜索隐藏空分组。iOS 平铺模式此前还验证了软键盘提交和 VoiceOver 朗读。 |
| command | 支持分组过滤、空态、禁用项和回车选择首个可用结果。缺少对话框、加载状态、footer 和逐项快捷键。 |
| context-menu | 使用系统右键或长按菜单。调用方可传入系统菜单视图，Compose 的位置、portal、子菜单和条目 DSL 有独立 API。 |
| dialog | 原生 sheet 显示标题、说明、内容和关闭按钮。iOS 模拟器与 macOS 已验证 Return、Escape 和关闭后的触发器焦点。Compose 另有遮罩、portal、尺寸与页脚控制。 |
| drawer | 支持底部面板、遮罩点击、拖动关闭、减少动态效果和 `onDismiss`。iOS 模拟器与 macOS 已验证初始关闭焦点、Return、Escape 和键盘关闭后归还焦点。macOS 已验证向下拖动关闭和向上拖动边界。Nova 原生窗口还覆盖同轮程序化关闭、退场按键拦截、反向期间松键配对和归还焦点后的直接复开。Compose 另有多方向、吸附点和背景缩进。 |
| dropdown-menu | 自定义外部触发器外观，菜单内容走 SwiftUI Menu。Compose 可控制菜单锚点、portal、焦点和自定义条目状态。 |
| emoji-text | Apple 系统彩色 emoji，可保留 ZWJ 等 Unicode 序列。Compose 使用自己的 emoji 图形与替换逻辑。 |
| empty | 支持符号、标题、说明和操作 slot。缺少 Compose 的默认/虚线框变体和说明换行策略。 |
| field | 纵向显示标题、说明、错误及任意输入。缺少 FieldSet/Legend、横向/响应式排列及 Compose 的分组语义。 |
| hover-card | 触发器和卡片有延迟打开、指针离开后延迟关闭，并支持触摸长按。Compose 另有共享 provider、位置和更完整的指针过渡控制。 |
| icon | 支持 SF Symbols、动态字号和可选无障碍标签。Compose 可传入任意 ImageVector 并选择图标变体。 |
| input | 原生单行输入，支持错误、禁用和编辑时的边框反馈。预设控制绘制高度并随 Dynamic Type 放大，整体最小高度为 44 pt。iOS 15 起，未绘制的上下触控区域也能聚焦。iPhone 已验证 Mira 外缘输入、中心点击和外部 `.focused` 聚焦及清除。密码、数字等内建类型和其余 Compose 输入样式另见待验能力。 [iPhone 焦点 A/B](https://github.com/csdog/compose-foundation/actions/runs/47258720411/artifacts/15806273572) · [几何与字号](https://github.com/csdog/compose-foundation/actions/runs/47261720590/artifacts/15806858467) |
| input-group | 横向 leading/content/trailing slots。Compose 还支持上下 addon、组合焦点及明确的 input/textarea/button slots。 |
| input-otp | 使用一个定长数字绑定和原生编辑字段，iOS 字段标记为一次性验证码。Nova 使用连续的 32 pt 格，可通过 `groupBreaks` 加入分隔符。字母数字模式及逐槽选区控制仍待补齐。 |
| item | 支持媒体、标题、说明、操作。Compose 有尺寸、变体、群组和独立 header/footer。 |
| kbd | 显示单个键符及 themed 键帽。Compose 另有组合键分组 slot。 |
| label | 主题文本，支持禁用降权。Compose 的可点击、自定义内容和关联输入行为需要用原生可访问性 API 或外部容器提供。 |
| marker | plain、separator、border 三种文本标记。缺少 Compose 的独立图标和内容 slots。 |
| menubar | 分组入口支持共享打开状态、键盘移动、跳过禁用项、Return 执行和 Escape 关闭。iOS 26.2 模拟器已验证打开后的项目导航及跨菜单切换。Compose 另有子菜单和独立 radio/checkbox 条目。 |
| message | 收发对齐、作者、时间和内容。没有 Compose 的头像、消息组、独立 header/footer slots。 |
| message-scroller | 保留末尾跳转、顶部回调和绑定接口。iPhone 实际滑动和 macOS AppKit 滚轮均验证离开末尾时暂停、追加时保留阅读位置以及回到末尾后继续跟随。iPhone 同时验证跳转按钮路径。Base Rhea 状态示例的深浅色截图在同一模拟器复拍一致。上游状态覆盖层、任意锚点及可见 ID 尚未对齐。 [macOS A/B](https://github.com/csdog/compose-foundation/actions/runs/46847493922/job/143343410313) · [iPhone 截图与触控](https://github.com/csdog/compose-foundation/actions/runs/46849373921) |
| navigation-menu | 支持横向内容 slot、分组触发器和关联弹层。Compose 另有独立 viewport 和 indicator API。#102 的 macOS 两种键盘模式通过 LTR／RTL 和混排链接。紧凑 iPhone 触控打开后，LTR／RTL 均通过真实硬件键从空分组切换到全禁用和可选分组，验证 Escape 归焦、直接复开及单次有效选择。#102 最新候选的 250 pt 视口已通过两向实际复验，Escape 后屏幕外的 Edit 滚回可见区，首个 Return 直接重开。冷启动的纯键盘入焦继续跟踪。 [溢出原型](https://github.com/csdog/compose-foundation/actions/runs/47440891246/artifacts/15898084535) · [正式复验](https://github.com/csdog/compose-foundation/actions/runs/47444954263/artifacts/15901990461) [macOS](https://github.com/csdog/compose-foundation/actions/runs/47231477082) · [iPhone](https://github.com/csdog/compose-foundation/actions/runs/47414763990/artifacts/15891877397) |
| pagination | 前后按钮、页码窗口、省略和当前页绑定。Compose 另有专门的首末按钮和内容 slots。 |
| popover | iOS 和 macOS 使用锚定的无箭头圆角面板，默认居中显示在触发器下方，间距 4 pt，并根据可用空间翻转或调整位置。`arrowEdge` 指定首选方向，`onDismiss` 在窗口关闭后调用。iOS 模拟器已验证面板内键盘焦点、Return、Escape、触控关闭和跨窗口还原触发器焦点。 |
| progress | 支持范围归一化、动画、减少动态效果与百分比无障碍语义。可显示标题和自定义值，英文和阿拉伯语 RTL 与纯轨道共六张 iPhone 17 Pro Max 截图复拍通过。同次原生 AX 树确认三个进度控件分别只出现一次，英文和阿拉伯语值为 66%、56%、٥٦%。当前 iPhone 17 Pro 录屏中，LTR 和 RTL 从 50 pt 增至 150 pt 均耗时约 143 ms。反转两侧的可见宽度均为 95 pt，随后平滑回到 50 pt。macOS 呈现层专项验证了双向填充、中途反转和减少动态效果，当前提交 `71e4b403` 的原生动效回归通过。实际 VoiceOver 与自定义 Track、Indicator slot 待验收。 [iOS Review](https://github.com/csdog/compose-foundation/actions/runs/46807886954/artifacts/15575912996) · [AX 证据](https://github.com/csdog/compose-foundation/actions/runs/46807886954/artifacts/15575543644) · [iPhone 动效录屏](https://github.com/csdog/compose-foundation/actions/runs/47024890737/artifacts/15680854449) · [macOS 呈现层专项](https://github.com/csdog/compose-foundation/actions/runs/47051023172/job/144062696420) · [当前 macOS 复验](https://github.com/csdog/compose-foundation/actions/runs/47051681884/job/144064991090) |
| questionnaire | 单选、多选、文本题、验证、回退、跳过及提交可用。缺少 Compose 的快捷键、题定义 slots、重置与部分进度状态 API。 |
| radio-group | 支持纵向单选和禁用。Nova 使用 16 pt 圆形控件、8 pt 选中圆点和深色未选中底色。iOS 每项至少保留 44 × 44 pt 点按区域。横向布局、键盘方向键导航和其他示例仍待验收。 |
| resizable | 支持双窗格纵向/横向比例、拖动限制、RTL 和无障碍增减。拖动读取全局坐标，避免手柄移动改变手势参考点。Compose 另有专门的状态与面板 slots。 |
| scroll-area | 使用原生 ScrollView，支持滚动轴和指示器。缺少 Compose 的独立滚动条、显隐策略、lazy API 和拖动 thumb 配置。 |
| scroll-fade | 按所选边缘和固定距离加渐变遮罩。和 Compose 的静态 overload 对应，缺少按可滚动方向和偏移量驱动的 overload。 |
| select | 原生 Menu 支持单选、占位、选中图标、禁用项和原生分区标题。iOS 模拟器及 macOS 已验证分区、禁用状态、指针选择及无障碍值。Compose 另有尺寸、变体及不同面板位置。 |
| separator | 横纵向装饰性分隔线可用。边缘颜色和屏幕像素由 SwiftUI/theme 决定。 |
| sheet | 原生 sheet 支持标题、内容、Done、Escape 和 `onDismiss`。iOS 模拟器与 macOS 已验证初始关闭焦点、Return、Escape 和关闭后的触发器焦点。Compose 具备 top/end/bottom/start 方位与独立 header/footer/close slots。 |
| shimmer | 支持开关、穿过内容的光带、减少动态效果。Compose 另有文本遮罩及可调颜色、宽度、方向、时序。 |
| sidebar | 可开关侧栏，宽容器并排、窄容器遮罩，支持逻辑起始侧或末尾侧。可见触发器绑定展开状态，带可配置的 Command+B。紧凑侧栏支持 Escape 关闭。紧凑关闭态截图、键盘和 RTL 待验，菜单 slots 与图标折叠仍待对齐。 |
| skeleton | 支持静态主题占位圆角。Compose 默认包含 pulse 动画。 |
| slider | 支持单值范围和步长。iOS 17、macOS 14 起，Nova 使用 4 pt 轨道、12 pt 滑块与 RTL 方向，系统提供可调整无障碍语义。较早系统继续用原生 Slider。纵向和双滑块范围仍待补齐。 |
| spinner | 系统不定进度控件及无障碍标签。Nova 使用主题 foreground 的环形指示器，macOS 验证了首次出现、重现和减少动态效果。其他预设的静止圆形指示器使用与动态状态相同的 primary 色，外形为系统活动指示器的近似。 [原生动效](https://github.com/csdog/compose-foundation/actions/runs/46796856344) |
| stepper | 支持当前、已完成状态和点击回调。Compose 的横向排列、连接线与描述 slots 未移植。 |
| switch | Nova 使用 32 × 18.4 pt 轨道、16 pt 滑块和至少 44 pt 高的触控区域。iOS 15、macOS 12 起使用系统 Toggle 提供无障碍语义，较早系统提供按钮及开关状态。其余预设使用原生 SwiftUI Switch。小尺寸和组合字段仍待对照。 |
| table | 支持标题、数据行、列宽、排序与水平滚动。Compose 有任意内容单元格、caption/footer 和独立表结构 slots。 |
| tabs | 支持选择绑定、禁用、横向 tabs 与内容切换。iOS 17 / macOS 14 起提供左右键、Home / End、禁用项跳过，以及自动或手动激活。iOS 26.2 模拟器已验证 LTR、RTL、跨组 Tab、长列表滚动、自动激活及手动模式的独立焦点与提交。macOS 15.6.1 已验证自动模式跳过禁用项、跨组 Tab 和手动激活。Compose 另有纵向、list variant 和独立焦点移动 API。 |
| text | 支持标题、headline、正文、caption 和 muted 文本。Compose 有更多主题字体角色及自定义内容和样式参数。 |
| textarea | 原生 TextEditor 支持多行绑定、独立占位文字及错误边框。Nova 最小高 64 pt，iOS 16 和 macOS 13 起隐藏系统滚动背景。自动增高和自定义焦点样式仍待补齐。 |
| theme | SwiftUI 环境支持自定义深浅色、圆角及 Vega、Nova、Maia、Lyra、Mira、Luma、Sera、Rhea 八种样式。预设为通用圆角、按钮尺寸、输入框绘制高度、卡片和 Popover 间距、部分字体和动效提供默认值。iPhone 已验证八套预设在深浅色下保留编辑和保存状态，并验证默认主题 → Mira → 默认主题时原编辑器、已输入文字和调用方焦点持续有效。Compose 的配色集合、图表色及各组件状态样式仍有差别。 [原生切换记录](https://github.com/csdog/compose-foundation/actions/runs/47273083592/artifacts/15814732157) |
| toast | 支持原有单条通知和 `ToastState` 队列。队列默认显示最新三条，支持深浅色、变体图标、可选操作、逐条关闭、清空和独立计时。面板目前纵向展开。堆叠展开、滑动手势、优先级播报和多操作仍待对齐。 |
| toggle | 可绑定选中、禁用及自定义标签。Nova 支持普通、描边和三个尺寸。描边书签的状态已截图。 |
| toggle-group | 支持单选、多选、是否允许空选择、禁用以及自定义图标标签。Nova 与 Toggle 共用外观。纵向布局和组内方向键导航仍待补齐。 |
| tooltip | Nova 支持反色气泡、方向配置、悬停延迟和绑定显示。iOS 继续提供长按提示及无障碍 hint。共享 provider、边界自动换边、滚动容器裁剪、自动键盘焦点触发和 RTL 上屏验收待补。 |
| trace | 支持状态、标题和可展开内容。Compose 的多行跟踪、独立图标、描述和链接 slots 未移植。 |

## Button 逐帧对比

将 shadcn/ui 官方 Base UI Button 的首个 Outline 示例与 iPhone 17 Pro 模拟器上的 `Shadcn.ButtonStyle(.outline)` 对照。双方均用 Nova 浅色和相同的 “Button” 标签。Web 连续采集 25 张截图。旧版 SwiftUI 采集 34 帧，按住时文字和边框随整个按钮一起淡化。Web 在约 0.75 秒的触屏按压结束后测到 1 CSS px 的下移再复位。以 Web 的 `pointerup` 和 SwiftUI 点击计数首次变化的帧为各自的时间零点。[官方示例](https://ui.shadcn.com/docs/components/base/button)

新版使用 SwiftUI `ButtonStyle` 的原生按压状态，以 150 ms 曲线平移 1 pt。开启减少动态效果后直接切换位置。新版模拟器复拍 39 帧，按住时文字下移约 3 个物理像素且亮度保持稳定，松手后回到起始位置。无障碍树确认触控区域仍高 44 pt，实际按钮动作只执行一次。iOS 14 模拟器目标编译、macOS 11 部署目标的 Swift Package 构建及 69 项 SwiftUI registry 重新生成均通过。当前对比覆盖触屏输入，Web 和 SwiftUI 下移动作的时机仍有差异。

## Popover 收起态视觉验收

验收范围为 Nova 默认变体的收起态，覆盖浅色和深色。SwiftUI 审计应用用 `Shadcn.ButtonStyle(.outline)` 和 `Popover` 组装可打开的触发器。审计应用复用仓库内的 Geist Medium 字体。按钮外观与点击区域分别高 32 pt 和 44 pt。

iPhone 17 Pro（iOS 26.2、Xcode 26.2）每个主题各渲染两次。每对原生 PNG 完全一致。将上游 720 × 520 画布裁到同一 402 × 520 区域，按 1 pt 对 1 CSS px 比较，保留全部可见控件。浅色和深色的按钮均位于左上角 24 pt，文字位置和背景一致。像素差异限于按钮区域，涉及边缘及字形抗锯齿和深色填充的 1 级灰度差。展开态和键盘激活态有独立的参考图，本次审核覆盖收起态。[shadcn 参考与来源](https://github.com/csdog/compose-foundation-baselines/blob/df707eeb146db4b3bb2b23ba8306444039f6e541/shadcn/popover/Index.md) · [浅色与深色审核附件](https://github.com/csdog/compose-foundation/actions/runs/45975773617/artifacts/15187598129)

### 扩展 Popover 截图验收

SwiftUI iOS 的计划包含默认态的收起、展开、键盘聚焦和键盘激活，以及 Basic、Alignments、Form 和 RTL 的收起与展开。每个用例采集浅色和深色，合计 24 张。Alignments 的参考图展开 Start，RTL 的参考图展开「يسار」。两个示例里的其他触发器仍可使用。布局使用 `Popover` 的 start、center、end 对齐与限宽，常规调用仍以安全区约束弹层。

采集程序将触发器和弹层窗口绘制到同一张 PNG。它按 1 pt 对 1 CSS px 对照参考图。RTL 按计划内的原点裁切 Web 画布，完整保留两排触发器和弹层。键盘截图使用预设状态和原生输入框焦点，实际发送硬件按键的行为由下文焦点脚本独立验收。[shadcn Popover 截图及来源](https://github.com/csdog/compose-foundation-baselines/tree/main/shadcn/popover)

在 iPhone 17 Pro（iOS 26.2）上，两轮各 24 张 PNG 逐文件一致。展开图同时保留触发器、背景和完整面板。当时的候选图使用固定深色填充。当前描边触发器使用 `input.opacity(0.3)`，与 shadcn 的 `input/30` 配方一致。Web 和 iOS 的文字光栅化、圆角与阴影仍有像素差异，逐项差异图收录在审核附件。macOS Swift Package 构建通过。[验证运行](https://github.com/csdog/compose-foundation/actions/runs/45988767609) · [24 张实拍与 shadcn 对照](https://github.com/csdog/compose-foundation/actions/runs/45988767609/artifacts/15192533031)

### SwiftUI `PopoverTrigger` 入口

将同一个绑定传给 `PopoverTrigger` 和 `Popover`，并把 modifier 应用到触发器以定位面板。触发器使用原生按钮，向辅助技术报告 Expanded 或 Collapsed。

```swift
import ComposeFoundationSwiftUI
import SwiftUI

struct PopoverExample: View {
    @State private var opened = false

    var body: some View {
        PopoverTrigger("Open popover", isPresented: $opened)
            .modifier(Popover(isPresented: $opened) {
                Button("Close popover") { opened = false }
            })
    }
}
```

在 iPhone 17 Pro（iOS 26.2）上使用 `--popover-focus --popover-trigger` 入口，确认点按打开、Escape 与点按关闭、收起状态和再次点按打开。在 macOS 的完整键盘导航中，原生 Button 对照和 `PopoverTrigger` 均通过 Escape 后第一次 Space 复开，并各回调一次。同一 iPhone 的完全键盘控制专项也通过 Space 打开、Escape 关闭与首次 Space 复开。真机 VoiceOver 和 macOS 跟踪期间的真实应用失活待验。 [硬件键原始记录](https://github.com/csdog/compose-foundation/actions/runs/47251869507/artifacts/15802983992) [iPhone 报告](https://github.com/csdog/compose-foundation/actions/runs/47247519270/artifacts/15795505883) · [macOS 原生日志](https://github.com/csdog/compose-foundation/actions/runs/47248400773/job/144757473908)

## 复现

运行 `python3 scripts/verify_swiftui_parity_audit.py` 可在 Linux 或 macOS 核对逐项表和生成的 SwiftUI registry。脚本报告缺项、多项及重复条目。原生验收结果见各条目的运行记录。

```sh
python3 shadcn/registry/build.py
xcrun swiftc -parse-as-library -target arm64-apple-macos11.0 -swift-version 6 \
  shadcn/iosApp/Sources/ComposeFoundationSwiftUI/*.swift \
  shadcn/iosApp/validation/AuditFixtures.swift \
  shadcn/iosApp/validation/RenderAudit.swift -o /tmp/compose-foundation-render-audit
/tmp/compose-foundation-render-audit build/shadcn-registry/swiftui/registry.json build/shadcn-audit/swiftui/macos
```

渲染程序要求 fixture 和 registry 条目一一对应，在 macOS AppKit 容器中输出浅色与深色图。iOS 使用同一套 fixture，由 `IOSAuditApp.swift` 和 `IOSAuditInfo.plist` 组成独立模拟器应用，构建时将 SwiftUI 的 `registry.json` 放入应用 bundle。渲染结果保存到应用容器的 `Documents/ParityAudit`。

iOS 审计应用以 iOS 14.0 为部署目标。用 iOS 26.2 SDK 构建后，二进制记录的最低版本为 14.0。在 iPhone 17 Pro（iOS 26.2）上，该构建成功写出全部 69 个条目的 138 张深浅色截图及 `result.txt`。

菜单、popover 和系统对话框的 fixture 使用收起状态。源码差异来自组件实现核对。截图用于查看 SwiftUI 样例。Compose 像素匹配以及手势、键盘和 VoiceOver 需要独立的交互回归测试。

启动 iOS 审计应用时传入 `--combobox-interaction` 可打开单选和多选测试页。macOS 可构建同一测试页。

```sh
xcrun swiftc -parse-as-library -target arm64-apple-macos11.0 -swift-version 6 \
  shadcn/iosApp/Sources/ComposeFoundationSwiftUI/*.swift \
  shadcn/iosApp/validation/AuditFixtures.swift \
  shadcn/iosApp/validation/MacComboboxAudit.swift -o /tmp/compose-foundation-combobox-audit
/tmp/compose-foundation-combobox-audit
```

在测试页打开单选框，等待搜索框获得焦点。按两次 ↓ 再按回车会跳过禁用的 Restricted 并选中 Advanced。重新打开后按 ↑ 再按回车会选中 Network。按 Escape 应关闭列表并保留已选值。多选框可用来复验选项的选中状态和 chip 的移除标签。

iOS 26.2 的 iPhone 17 Pro 模拟器运行了实际 VoiceOver。使用 VoiceOver 左右导航键移动焦点，并从 VoiceOver 字幕面板核对朗读。多选触发器会读出当前值，搜索框朗读一次 “Search” 和文本栏角色，General 会读出已选中，Restricted 会读出不可用。VoiceOver 运行期间，通过无障碍按下操作选中 Advanced、关闭列表并移除 “Remove Advanced” chip。字幕面板确认了 Advanced 的已选状态、移除按钮名称，以及移除后触发器只读出 General。

iOS 模拟器的自动回归也核对了触发器当前值、移除按钮名称和选项的已选与禁用状态。列表展开后的自动描述审计另外报告了三个缺少描述的系统键盘预测词单元格。

iOS 模拟器的 `ComboboxUITests.swift` 覆盖方向键高亮、软键盘提交、触控和无障碍语义，可加入以 iOS 审计应用为目标的 UI 测试 target。硬件 Return 和 Escape 在 iOS 26.2 上另用 idb USB HID 事件验收。打开单选框后依次发送键码 81、81、40，应关闭列表、选中 Advanced。重新打开后发送 82、41，应关闭列表并保留 Advanced。

启动 iOS 审计应用时传入 `--choice-groups-interaction`，再运行 `validation/verify_choice_groups.py`。测试覆盖 Combobox 分组的标题语义、跨组键盘导航、搜索空态、多选和移除 chips，以及 Select 分区标题、禁用项和选择结果。两个组件的独立 SwiftUI registry 条目均通过 iOS 14 和 macOS 11 类型检查。

macOS 15.6.1 的审计应用也接受 `--choice-groups-interaction`。在实际窗口打开 Grouped Combobox，等 Search 获取焦点后按两次 Down 和 Return，从 Fruit 跨到 Vegetables，跳过 Apricot 并选中 Carrot。再次打开并输入 `cel` 后，树中只剩 Vegetables 和 Celery，Escape 保留 Carrot。多选框从两个组选中 Apple 与 Carrot，点 Done 后移除 Apple，触发器只显示 Carrot。Grouped Select 的原生菜单显示 Fruit、Vegetables 和禁用的 Apricot，选择 Carrot 后核对了菜单关闭及触发器无障碍值。

启动审计应用时传入 `--tabs-interaction` 或 `--tabs-manual-interaction` 可打开 Tabs 测试页。在 iOS 26.2 模拟器开启完全键盘控制后，自动模式下按右键会从 Overview 跳过 Restricted 选中 Activity，Home 和 End 会跳到首项和末项，末项再按右键回到首项。手动模式下，同一次右键只将焦点移到 Activity，按 Space 后才切换面板，从 Activity 按右键再按 Return 会选中 Settings。

同一测试页接受 `--tabs-rtl` 和 `--tabs-overflow`。在模拟器的完全键盘控制服务运行时，`validation/verify_tabs_keyboard.py` 通过 idb USB HID 验证 RTL 方向键、跨组 Tab、手动 Return，以及长列表最后一个标签可完全滚入可视区域。脚本新增 `--tabs-disabled` 场景，核对方向键、End、Space 和 Return 不改变两个已禁用的 tab strip 的选择。启用系统的完全键盘控制时，系统接管部分方向键和 Space 行为，自动模式会在组内焦点移动时同步选择。组件的自定义方向键处理采用 iOS 17、macOS 14 起提供的 SwiftUI API。包仍支持 iOS 14、macOS 11，较早系统走原生 Button 的选择路径。

本轮以 shadcn `0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4` 的 Base UI / Nova 为参考。Tabs 整组禁用后退出键盘焦点路径，方向键和激活键不写入选择绑定。Menubar 与 Navigation Menu 共用同一规则，整组禁用时关闭已打开的菜单。iOS 上如果原触发器在关闭时已移除或禁用，焦点回到首个可用触发器。Swift 6 语法检查与 Calendar 的连续月、月份选择和年份边界状态回归已在 Linux 通过。本轮 Tabs 和菜单的新增用例仍需在 Apple 系统上运行。[Tabs 禁用示例](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/examples/base/tabs-disabled.tsx) · [Nova 样式](https://github.com/shadcn-ui/ui/blob/0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4/apps/v4/registry/styles/style-nova.css)

Tabs 的焦点目标和选择写回规则现在可用纯 Swift 独立复验。18 条断言覆盖焦点入口、LTR/RTL、方向键循环、首末项、失效焦点、自动与手动激活，以及重复事件的去重。SwiftUI registry 的 Tabs 安装项包含导航源码。

```sh
mkdir -p build/shadcn-audit/swiftui-linux
swiftc -swift-version 6 -parse-as-library \
  shadcn/iosApp/Sources/ComposeFoundationSwiftUI/FoundationTabsNavigation.swift \
  shadcn/iosApp/validation/TabsNavigationAudit.swift \
  -o build/shadcn-audit/swiftui-linux/tabs-navigation-audit
build/shadcn-audit/swiftui-linux/tabs-navigation-audit
```

在 Linux 上用 isim 0.36.0（兼容 iOS 18）、Swift 6.2.4 和 LLVM 21 编译并运行了独立探针。Tabs 实测 LTR/RTL 跳过禁用项、自动切换、手动 Return/Space 提交、Home/End、首项向后循环与整组禁用。Menubar 通过 Down 跳过禁用项、Return 执行 Save、Right 切组及 Escape 关闭后用 Down 重开原菜单。Navigation Menu 通过 Right 切组和 Return 执行 User guide。Dialog 用 Return 关闭，Sheet 用 Escape 关闭，Drawer 用两键分别关闭。三个弹层均核对了关闭回调计数和焦点归还。[isim 的 SwiftUI 焦点和键盘覆盖](https://github.com/kolabs-dev/isim/blob/v0.36.0/docs/frameworks/SwiftUI.md#focus--keyboard)

isim 上还验证了 Combobox 分组标题与触控选择、Calendar 双月显示及月份和年份切换、Toast 队列显示上限与 Undo、Carousel 拖动松手后切页与外部绑定，以及 Theme 的八个预设菜单项、切换 Lyra 和深色后保留保存计数。探针在临时源码中适配了 isim 的 `defaultFocus` 签名，弹层和其余独立探针用 Swift 5 语言模式编译。主题探针省去了依赖 `TextField` 旧初始化器的输入框。

后续在同一版本 isim 上完成了三项补验。Popover 探针在临时适配中把 `UIWindow.makeKey()` 接到该运行时的 `makeKeyWindow()`，观测到打开后焦点进入面板、Return 关闭、按 P 从原触发器重开、Escape 关闭，每次关闭只回调一次并归还焦点。Select 探针使用等价的组索引范围及 `Section` 构造方式，观察到两个分区的选项、禁用 Apricot 后选择值保持为空，以及选择 Carrot 后关闭并写回。Carousel 的临时探针记录了 LTR 和 RTL 手势期间连续变化的布局位移，绑定在松手前保持第 1 页，松手后切到第 2 页。Apple 模拟器和 macOS 仍是原生焦点验收环境。探针源码、界面树与断言结果位于 `build/shadcn-audit/swiftui-linux/isim/`。

Linux 回归继续使用 isim。agent-sim 试跑已结束，安装停在磁盘检查，未产生 SwiftUI 界面验收结果。当前 Linux 实例可运行 Swift 状态回归，无法运行 Xcode 的 iOS Simulator 或 macOS AppKit 回归。下文的 Apple 实测记录对应此前的 iOS 26.2 和 macOS 15.6.1 构建，本轮 Tabs 和菜单变更仍需原生复验。

macOS Tabs 回归在活动图形会话中分别验证 LTR、RTL 及两种选择模式。用例覆盖跳过禁用项、Home/End、双向循环、选择绑定的写入次数、手动模式的 Space/Return，以及整组禁用后的键盘输入。

```sh
mkdir -p build/shadcn-audit
audit_dir="$(mktemp -d "$PWD/build/shadcn-audit/macos-tabs.XXXXXX")"
app_bundle="$audit_dir/TabsKeyboardAudit.app"
mkdir -p "$app_bundle/Contents/MacOS"
plutil -create xml1 "$app_bundle/Contents/Info.plist"
plutil -insert CFBundleExecutable -string TabsKeyboardAudit "$app_bundle/Contents/Info.plist"
plutil -insert CFBundleIdentifier -string com.toutiaoyan.compose.foundation.macos-tabs-audit "$app_bundle/Contents/Info.plist"
plutil -insert CFBundlePackageType -string APPL "$app_bundle/Contents/Info.plist"
xcrun swiftc -whole-module-optimization -parse-as-library -target "$(uname -m)-apple-macos14.0" -swift-version 6 \
  shadcn/iosApp/Sources/ComposeFoundationSwiftUI/*.swift shadcn/iosApp/validation/MacTabsKeyboardAudit.swift \
  -o "$app_bundle/Contents/MacOS/TabsKeyboardAudit"
for direction in ltr rtl; do
  for activation in automatic manual; do
    set --
    if [ "$direction" = rtl ]; then set -- "$@" --rtl; fi
    if [ "$activation" = manual ]; then set -- "$@" --manual; fi
    log="$audit_dir/$direction-$activation.log"
    open -F -n -W --stdout "$log" "$app_bundle" --args "$@"
    grep '^PASS: Tabs' "$log" || exit 1
  done
done
```

启动审计应用时传入 `--menus-interaction` 可打开 Menubar 和 Navigation Menu 测试页。上述 iOS 14 部署目标构建在 iPhone 17 Pro（iOS 26.2）上通过 `validation/verify_menu_keyboard.py`。实测 Menubar 触控打开后 Down 跳过禁用项，Return 执行选项，右键跳过禁用分组后切至 Edit，Escape 关闭后保留原操作结果。Navigation Menu 的右键从 Project 切至 Resources，Return 执行 User guide。

iPhone 紧凑布局在原生 sheet 的关闭回调里归还焦点。模拟器回归用硬件 Down 验证两类菜单的焦点归还。Menubar 从 File 切到 Edit 后按 Escape，再按 Down 会重开 Edit。Navigation Menu 从 Project 切到 Resources 后，Escape 或 Return 关闭，再按 Down 都会重开 Resources。每次关闭也会检查菜单项已经退出无障碍树。完全键盘控制服务开启时，系统可能接管横向键。

macOS 15.6.1 上，触发器栏和打开的菜单面板各持有自己的键盘焦点。两者记录方向键选定的活动项，按该项绘制焦点环并处理 Return。Menubar 和 Navigation Menu 都通过了 AppKit 完整回归。Down 跳过禁用项并执行 Save。Right 跳过禁用组切到 Edit，Escape 关闭后 Down 重开 Edit 并执行 Copy。在面板中切回 File 后可直接按 Return 执行 New。

使用 `validation/MacMenuKeyboardAudit.swift` 可独立复验。下例编译 macOS 14 及以上运行的审计应用，完整用例也检查整组禁用时关闭已打开的菜单，以及禁用期间的方向键和 Return。传入 `--actions-only` 可单独运行菜单内的禁用项跳过用例。

```sh
mkdir -p build/shadcn-audit
audit_dir="$(mktemp -d "$PWD/build/shadcn-audit/macos-menu.XXXXXX")"
app_bundle="$audit_dir/MenuKeyboardAudit.app"
mkdir -p "$app_bundle/Contents/MacOS"
plutil -create xml1 "$app_bundle/Contents/Info.plist"
plutil -insert CFBundleExecutable -string MenuKeyboardAudit "$app_bundle/Contents/Info.plist"
plutil -insert CFBundleIdentifier -string com.toutiaoyan.compose.foundation.macos-menu-audit "$app_bundle/Contents/Info.plist"
plutil -insert CFBundlePackageType -string APPL "$app_bundle/Contents/Info.plist"
xcrun swiftc -whole-module-optimization -parse-as-library -target "$(uname -m)-apple-macos14.0" -swift-version 6 \
  shadcn/iosApp/Sources/ComposeFoundationSwiftUI/*.swift shadcn/iosApp/validation/MacMenuKeyboardAudit.swift \
  -o "$app_bundle/Contents/MacOS/MenuKeyboardAudit"
open -F -n -W --stdout "$audit_dir/menubar.log" "$app_bundle"
open -F -n -W --stdout "$audit_dir/navigation.log" "$app_bundle" --args --navigation
grep '^PASS' "$audit_dir/menubar.log" && grep '^PASS' "$audit_dir/navigation.log"
```

启动审计应用时传入 `--overlay-focus` 可打开 Dialog 和 Sheet 测试页。运行 `validation/verify_overlay_focus.py`，分别从触控打开后用 Return、Escape 关闭，检查面板离开无障碍树、关闭回调只执行一次、对应触发器的 `FocusState` 恢复。脚本也验证通过公开的 `SheetTrigger` 点击打开和 Done 点击关闭。

`SheetTrigger` 冷启动的 Tab 和 Space 激活由完整键盘控制专项覆盖。该专项先在系统设置确认开启，再验证普通 SwiftUI Button 的键盘激活，并用同样的按键打开真实 `SheetTrigger`。关闭 Sheet 后直接按 Space，验证从同一触发器重开。 [复现脚本](https://github.com/csdog/compose-foundation/blob/6502f9929ef07b4e8431e0f3a22a6f7bf7f1915d/shadcn/iosApp/validation/probe_overlay_focus.sh) · [iPhone 验收](https://github.com/csdog/compose-foundation/actions/runs/46615153006/job/142530199125)

启动审计应用时传入 `--drawer-focus`，再运行 `validation/verify_drawer_focus.py`。在 iPhone 17 Pro 模拟器开启完全键盘控制后，Return、Escape、点击遮罩和拖动把手均能关闭 Drawer，每次关闭只触发一次回调。测试页通过只在触发器有焦点时处理的 D 键确认焦点已归还。打开时后台动作从无障碍树隐藏，点遮罩时后台动作计数保持为零。

macOS 15.6.1 上，共用关闭按钮接受普通键盘焦点后，Drawer、Dialog 和 Sheet 均通过初始 Return、Escape、单次关闭回调及触发器焦点归还回归。Drawer 的无障碍窗口树直接确认初始焦点位于 Close。窗口鼠标检查确认向上拖动保持打开，向下拖过阈值关闭一次，后台动作计数保持为零。一次短距离快拖也触发了关闭。慢速短拖的回弹和鼠标关闭后的触发器键盘焦点仍待复验。

下例运行 macOS 三类弹层的键盘回归。

```sh
mkdir -p build/shadcn-audit
audit_dir="$(mktemp -d "$PWD/build/shadcn-audit/macos-presentation.XXXXXX")"
app_bundle="$audit_dir/PresentationFocusAudit.app"
mkdir -p "$app_bundle/Contents/MacOS"
plutil -create xml1 "$app_bundle/Contents/Info.plist"
plutil -insert CFBundleExecutable -string PresentationFocusAudit "$app_bundle/Contents/Info.plist"
plutil -insert CFBundleIdentifier -string com.toutiaoyan.compose.foundation.presentation-focus-audit "$app_bundle/Contents/Info.plist"
plutil -insert CFBundlePackageType -string APPL "$app_bundle/Contents/Info.plist"
xcrun swiftc -whole-module-optimization -parse-as-library -target "$(uname -m)-apple-macos14.0" -swift-version 6 \
  shadcn/iosApp/Sources/ComposeFoundationSwiftUI/*.swift shadcn/iosApp/validation/MacPresentationFocusAudit.swift \
  -o "$app_bundle/Contents/MacOS/PresentationFocusAudit"
for kind in drawer dialog sheet; do
  open -F -n -W --stdout "$audit_dir/$kind.log" "$app_bundle" --args "$kind"
  test "$(grep -c '^PASS:' "$audit_dir/$kind.log")" -eq 2 || break
done
```

启动 iOS 审计应用时传入 `--popover-interaction` 可打开 Popover 测试页。在 iPhone 17 Pro 模拟器上，已确认无箭头面板显示在触发器下方，无障碍树包含内容和关闭按钮。点击关闭按钮、点击面板外部或发送硬件 Escape 后，触发器重新出现在无障碍树中。macOS 实现已通过类型检查。

启动 iOS 审计应用时传入 `--popover-focus`，再运行 `validation/verify_popover_focus.py`。在开启完全键盘控制的 iPhone 17 Pro 模拟器上，面板内的 `FocusState` 获取初始焦点，Return、Escape、点外侧和点关闭按钮均各触发一次 `onDismiss`。测试页用仅由已聚焦触发器处理的 P 键复验重新打开。macOS 15.6.1 修复了子面板显示后仍未取得键盘焦点的问题。独立 AppKit 测试通过实际窗口派发按键事件，验证了面板和内容取得初始焦点、Escape 和 Return 各触发一次关闭回调、父窗口及原触发器恢复焦点，以及按 P 重新打开。macOS VoiceOver 播报待验。

Nova 动效候选的同一原生源码在 iPhone 17 Pro（iOS 26.2）完成了正常开合与退出中反向重开。浅色录屏开场可读的中间帧显示面板向触发器偏移 3.3 pt、宽度约为稳定态的 97.7%、估计不透明度为 0.57，随后达到稳定位置。关闭时连续三帧上边缘保持在同一位置，宽度和不透明度同时下降。录像标记到首次可读画面的区间包含窗口挂载及采样延时，无法据此校准 100 ms 动画曲线。反向在关闭请求约 54 ms 后发生，复用了原来的托管窗口。正常及反向用例最后都只执行一次 `onDismiss`，原窗口恢复为 key window。仍需在该候选上验收硬件键盘、系统减少动态效果、VoiceOver 和翻转放置。 [原生日志](https://github.com/csdog/compose-foundation/actions/runs/46607922352/job/142505360133) · [录屏和时间轴](https://github.com/csdog/compose-foundation/actions/runs/46607922352/artifacts/15467739253)

上面构建的 macOS 审计程序也接受 `--drawer-focus` 和 `--popover-focus`，可打开同一套焦点测试页。两种模式均已通过 macOS 11 部署目标构建，实际按键和焦点行为可在 macOS 14 及以上验证。

在活动的 macOS 图形会话中运行 Popover 焦点回归。两次运行都在日志中输出 `PASS`。

```sh
audit_dir=$(mktemp -d)
app_bundle="$audit_dir/PopoverFocusAudit.app"
mkdir -p "$app_bundle/Contents/MacOS"
plutil -create xml1 "$app_bundle/Contents/Info.plist"
plutil -insert CFBundleExecutable -string PopoverFocusAudit "$app_bundle/Contents/Info.plist"
plutil -insert CFBundleIdentifier -string com.toutiaoyan.compose.foundation.macos-popover-audit "$app_bundle/Contents/Info.plist"
plutil -insert CFBundlePackageType -string APPL "$app_bundle/Contents/Info.plist"
xcrun swiftc -whole-module-optimization -parse-as-library -target arm64-apple-macos14.0 -swift-version 6 \
  shadcn/iosApp/Sources/ComposeFoundationSwiftUI/*.swift shadcn/iosApp/validation/MacPopoverFocusAudit.swift \
  -o "$app_bundle/Contents/MacOS/PopoverFocusAudit"
open -F -n -W --stdout "$audit_dir/escape.log" "$app_bundle"
open -F -n -W --stdout "$audit_dir/return.log" "$app_bundle" --args --return-only
grep '^PASS' "$audit_dir/escape.log" && grep '^PASS' "$audit_dir/return.log"
```

启动 iOS 审计应用时传入 `--toast-interaction`，再使用 `validation/verify_toast_queue.py` 验证显示上限、关闭后补位、仅关闭指定通知、Undo 回调、单条超时和全部清空。测试通过无障碍标签定位并实际点击按钮。iPhone 17 Pro 模拟器也检查了深浅色外观。macOS 另外运行了队列状态测试，验证隐藏通知可以到期，手动关闭和清空后的旧定时器不会影响新通知。

Calendar 和 Checkbox 的状态回归可单独运行。测试覆盖禁止选择范围外日期、反向区间、跨夏令时区间、完成后的重选、同日多选去除和三态激活。
两项新状态已在 iPhone 17 Pro 模拟器和 macOS 的深浅色样例中复验。单独安装 Calendar 或 Checkbox 后，均可通过 iOS 14 模拟器目标类型检查。

启动 iOS 审计应用时传入 `--calendar-navigation`，再运行 `validation/verify_calendar_navigation.py`。已通过 iPhone 17 Pro 模拟器触控验证纵向双月、跨月选区、月份和年份菜单、边界外日期及翻页禁用。macOS 上运行了导航状态回归，并在 740 pt 容器中检查了浅色和深色的并排双月渲染。

启动 iOS 审计应用时传入 `--carousel-interaction`，再运行 `validation/verify_carousel.py`。加入 `--carousel-rtl` 启动参数并给脚本传入 `--rtl` 可验收 RTL。iPhone 17 Pro 模拟器上，两种方向均确认页面在绑定改变前就随手势移动，短拖和到达边界时不翻页，按钮和外部绑定可翻页，未选中的页面不进入无障碍树，纵向滑动仍可滚动父视图。

macOS 审计应用也接受 `--carousel-interaction`，可附加 `--carousel-rtl` 打开相同的 RTL 样例。macOS 15.6.1 的 LTR 窗口实测确认鼠标左拖从第 1 页到第 2 页，右拖返回第 1 页。首尾越界拖动保持原页，外部绑定可以跳至第 3 页。滚轮能滚动父视图，同时保持页码。拖动中页面按钮未误触，稳定后无障碍树只提供当前页的操作。macOS 也运行了页高与越界绑定回归。鼠标按住期间的逐帧位移及 macOS RTL 鼠标路径仍待采样。

启动 iOS 审计应用时传入 `--theme-presets`，再运行 `validation/verify_theme_presets.py` 验证深浅色下切换八套预设、按钮尺寸和触控、切换前后保存状态。macOS 渲染了 16 组预设与深浅色的组合，并检查了自定义配色、圆角覆盖和旧初始化器的默认值。打包检查确认全部 69 项 SwiftUI registry 都包含同一份主题源码。

```sh
xcrun swiftc -parse-as-library -target arm64-apple-macos11.0 -swift-version 6 \
  shadcn/iosApp/Sources/ComposeFoundationSwiftUI/FoundationTheme.swift \
  shadcn/iosApp/Sources/ComposeFoundationSwiftUI/FoundationCalendarNavigation.swift \
  shadcn/iosApp/Sources/ComposeFoundationSwiftUI/FoundationCalendarSelection.swift \
  shadcn/iosApp/Sources/ComposeFoundationSwiftUI/FoundationCheckbox.swift \
  shadcn/iosApp/validation/SelectionAudit.swift -o /tmp/compose-foundation-selection-audit
/tmp/compose-foundation-selection-audit
```

### Message Scroller 的 iPhone 触控

在 Apple Silicon macOS 上选定已启动、已安装 iOS 审计应用的模拟器。在模拟器的辅助功能设置中关闭减少动态效果，以便覆盖动画跳转。HID 驱动会重启审计应用并打开 Message Scroller 测试页。

```sh
bash shadcn/iosApp/validation/with_simulator_hid.sh "$simulator_udid" \
  build/shadcn-audit/message-scroller-touch \
  shadcn/iosApp/validation/verify_message_scroller_touch.py \
  com.toutiaoyan.compose.foundation.audit
```

脚本先验证滑向旧消息后暂停跟随、追加时保留可见行的位置，以及滑回底部后恢复跟随。随后在持续追加时暂停，停止后测试长记录中的“跳到最新”。末条消息必须完整出现在视口内并保持可见。日志保存在 `verification.log`，设备驱动诊断保存在 `companion.log`。

iPhone 17 Pro／iOS 26.2 实测暂停跟随时，第 44 条消息保持在 y=502.8 pt。继续追加期间可以暂停。停止后点击“跳到最新”，第 1,364 条消息完整可见并恢复跟随。 [iPhone 实测日志](https://github.com/csdog/compose-foundation/actions/runs/47025365829/artifacts/15682285093)

### Tooltip 样式、悬停与关闭

对照 shadcn Base UI / Nova 的 `tooltip-demo.tsx`，保留 Hover 按钮和 Add to library 提示。Nova 使用反色圆角气泡、指向触发器的箭头和可配置的悬停延迟。原初始化器继续可用。iOS 保留长按和原生无障碍提示，macOS 的非 Nova 原有调用沿用系统帮助。调用方也可以绑定显示状态，例如在已有键盘焦点状态变化时显示提示。

iPhone 17 Pro（iOS 26.2）使用 402 × 520 共同比较区域，收起与展开的四张深浅色截图复拍逐字节一致。SwiftUI 从按钮的 44 pt 操作区下缘放置气泡，气泡比参考低约 6 pt。Web 展开图带鼠标悬停填色，iOS 图通过绑定打开并保留按钮的静态外观。[截图与差异报告](https://github.com/csdog/compose-foundation/actions/runs/46067416555/artifacts/15232095750)

macOS 实际窗口调用悬停回调，验证配置的延迟、提前移出取消、已打开后移出关闭和禁用关闭。气泡显示在按钮下方，窗口保持 key 状态。SwiftUI 包构建与 Tabs 导航回归通过。系统指针路径、iOS 实际长按、Escape 和 VoiceOver 待单独验收。[macOS 回归日志](https://github.com/csdog/compose-foundation/actions/runs/46067416555/job/140736147725)

后续 macOS 检查补齐了 Escape、修饰键透传及同窗键盘焦点。最新候选增加了系统指针进入、停留时按 Escape、重新进入与离开，以及长文本在 288 pt 上限内换行的回归，待对应提交的 macOS 运行确认。窄窗气泡避让、iOS 实际长按及 VoiceOver 仍待验收。 [Escape 检查](https://github.com/csdog/compose-foundation/actions/runs/46666302610/job/143161359132) · [PR #34](https://github.com/csdog/compose-foundation/pull/34)
