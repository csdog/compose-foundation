# Create 页面与 Registry 对齐

参考 [shadcn/ui Create](https://github.com/shadcn-ui/ui/tree/a3ba5d44947e53034ac124f728e20b3b5b20e53f/apps/v4/app/%28app%29/%28create%29) 与同版本的 [选项定义](https://github.com/shadcn-ui/ui/blob/a3ba5d44947e53034ac124f728e20b3b5b20e53f/apps/v4/registry/config.ts)。本项目以 Base UI／Nova 为默认对照。对比官方当前默认配置时，显式选择同一风格和配色。

| 范围 | 验收 |
| --- | --- |
| 外观与预览 | 逐项选择风格、基础色、主题色、图表色、正文字体、标题字体、图标、圆角、菜单表面和强调。确认数据回写、实际预览、禁用组合和锁定后随机行为。覆盖两种预览、窄屏、深浅色、键盘和系统减少动态效果。 |
| 预设与导出 | 已有 `cf1` 导入继续可用，官方 v1／v2 用固定 CLI 向量验证。分别验证实现库、模板、monorepo、RTL 与 pointer 的归属。官方模板与 React 运行时选项属于官方项目导出，原生 Registry 用平台和实际可应用的主题选项。 |
| Registry | 用 stock shadcn CLI 将导出的本地配置和现有组件一并安装到干净的 CMP、Jetpack Compose、SwiftUI 工程。分别核对生成文件、应用后的实际行为及原有组件导出，保留既有安装命令和条目。 |
| 逐帧 UI | 使用同一浏览器、视口、主题、设备缩放、方向和输入时序。至少对照打开设置、提交选择、切换预览、打开与关闭预设和导出对话框。保留实际采集的时间戳和原图，在报告注明缺帧和运行时差异。 |
| 审查 | 在同一提交独立审查交互正确性和安全性。复核输入长度、解析边界、文件路径、终端命令、生成代码、剪贴板数据和浏览器采集工件。修复已证实问题后复跑适用检查。 |

初步核对确认旧版已有 Create 页面和本地预设，但菜单选项未应用到组件示例，三个 React 实现选择也没有对应的原生运行时。官方预设编码的十个外观字段与项目参数分开。官方菜单在半透明时只允许 Subtle。圆角选择在 Lyra／Sera 固定为 None，Rhea 禁用新增 Large 选择。

旧版编码中存在已下架的 Gray 基础色。可以识别其官方编码，当前 Create 无法将它应用为原生配色。仍支持普通的七种现行基础色。

预览 02 的样式卡片含 View 下拉菜单，可用键盘或指针验证表面和强调设置。Default 沿用预览主题，Inverted 在菜单内使用深色主题。实色菜单的 Subtle 使用 accent 色与对应文字色，Bold 使用 primary 色与对应文字色。跨平台 Compose 弹出层使用官方的 70% popover 表面、10% foreground 高亮和 5% foreground 分隔线。共享弹出层没有背景模糊和饱和度滤镜，半透明区域以当前平台的背景合成结果为准。 [官方菜单主题](https://github.com/shadcn-ui/ui/blob/a3ba5d44947e53034ac124f728e20b3b5b20e53f/apps/v4/app/%28app%29/%28create%29/components/design-system-provider.tsx) · [半透明规则](https://github.com/shadcn-ui/ui/blob/a3ba5d44947e53034ac124f728e20b3b5b20e53f/packages/registry/src/transformers/transform-menu.ts)

## 复验

- JVM 使用 `./gradlew :app:shared:jvmTest --tests '*Create*Test'`。逐项核对旧版与官方预设、菜单和圆角边界、导出参数与 Shuffle 锁定。
- Create 预览使用 [Web 实时采集](web-motion-capture.md)。实际输入前保持相同风格、主题和窗口尺寸。用报告的原始采样时间检查是否足以观察中间帧。
- 原生安装在 Get Code 里选 Native Registry。将 JSON 保存为 `compose-foundation-preset.json`，再运行复制的安装命令。CMP、Jetpack Compose 和 SwiftUI 接入样式、基础色、强调色和圆角。字体、图表、菜单及 React 运行时选择保留各自的预览或 Web 导出语义。

### Heading 实拍记录

同一 Nova／浅色／1440×1000 起始条件下，`f0b2fcb6` 与 shadcn 官网 `?preset=b0` 的原生鼠标录制实测了打开 Heading。分别保留 212 和 122 次真实读屏。该版本的本地列表盖住设置栏并延伸到视口底部，上游在设置右侧打开，并限制滚动列表高度。首次看见列表的采样约为 1036 ms 和 267 ms，数值受当次浏览器及宿主影响。修改后需回归桌面锚点、窄屏方向、列表滚动、字体分组和键盘选择。

锚点修复后的 `421bb2a1` 按同一 Nova 预设复拍，保存本地 182 和官网 121 次真实读屏。测得本地浮层范围 x208–490、y437–823，官网为 x223–433、y445–831。两边外框均高 386 px，本地宽 282 px，官网宽 210 px。另一次实际浏览器操作验证了桌面列表向右展开、滚动到 Instrument Serif 并提交。浮层首次可见的采样约为 335 ms 和 216 ms，不能据此推断 CSS 动效时长。

已发布 Web 源码 `88061c7d` 在相同 Nova 预设、1440 × 1000、DPR 1 下重拍 Heading。生产包记录了 151 次显示读取，参考沿用同环境先前的 121 次 shadcn 官网读取。两边浮层实测宽 210 px。Geist 选项在生产包中高 28 px，上游为 32 px。固定参考的设置项使用 `text-sm font-medium`、`py-1.5` 的面板专用布局。用相同 token 修正该行，并在下一次原生读屏中核对。 [固定 Picker 源码](https://github.com/shadcn-ui/ui/blob/a3ba5d44947e53034ac124f728e20b3b5b20e53f/apps/v4/app/%28app%29/%28create%29/components/picker.tsx#L228-L271)

上游桌面 Font 和 Heading 还支持鼠标停留及键盘高亮的临时预览，点击后保持面板打开。窄屏关闭面板，且不应用临时预览。本地实现把 50 毫秒稳定后的临时值只应用于画布，鼠标和键盘共用选项焦点。移出、关闭以及打开其他弹窗会清除未提交的预览。预设导出、Registry 和撤销仍读取已提交配置。[固定字体选择器](https://github.com/shadcn-ui/ui/blob/a3ba5d44947e53034ac124f728e20b3b5b20e53f/apps/v4/app/%28app%29/%28create%29/components/font-picker.tsx#L123-L167)

桌面临时预览覆盖 Style、Base Color、Theme、Chart Color、Heading、Font、Icon Library、Radius、Menu 和 Menu Accent。单次选择只提交自己修改的字段。Menu 将 Color 和 Appearance 分为独立选择，深色模式禁用 Inverted，Translucent 仍应用 Subtle。紧凑布局在选择后关闭菜单。Base 的 React 架构属于导出参数，在桌面保留菜单供继续选择。 [固定 Menu 源码](https://github.com/shadcn-ui/ui/blob/a3ba5d44947e53034ac124f728e20b3b5b20e53f/apps/v4/app/%28app%29/%28create%29/components/menu-picker.tsx#L56-L201)


### Create 交互逐帧复验

源码 `cb87fca0` 的开发包和官方 Create 的 Nova `b0` 页面在同一 Chromium、1440 × 1000、DPR 1、浅色下采集了六组交互。用真实指针按下和 Escape 按键对齐选择 Geist、切换预览 02、打开及关闭 Open Preset、打开及关闭 Get Code。每侧保留原始采样时间和真实画面，并用独立浏览器截图核对终态。官方页面及资源以受信任的 HTTPS 获取，采集时在本机回放。采样间隙保留在报告里。Get Code 对照各自的默认入口，本地打开 Native Registry，shadcn 打开 New Project。

### Web 导出

Get Code 的 shadcn Web 支持新项目命令和提示词、现有项目的完整预设／仅主题／仅字体，以及 `globals.css` 中的浅色和深色变量。现有项目使用固定版本的 shadcn CLI，CLI 的 `--only` 值分别为 `theme` 和 `font`。Theme 使用已提交的基础色、强调色、图表色、有效菜单强调和圆角。Web CSS 依照上游规则合并原始变量，Native Registry 保留原生平台的变量和安装逻辑。Radius 使用上游的 Default、None、Small、Medium、Large。导入旧版 `cf1` 的 Full 时，预览和导出按 Large 解析，并沿用样式限制：Rhea 用 Default，Lyra 和 Sera 用 None。旧预设里的 Primary 菜单强调仍可导出到 CSS。项目类型支持方向键，切换导出入口或重开对话框会保留应用范围。CSS 数据及对应的 MIT 许可随资源打包。 [固定主题数据](https://github.com/shadcn-ui/ui/blob/a3ba5d44947e53034ac124f728e20b3b5b20e53f/apps/v4/registry/themes.ts)
