# shadcn 组件开发与验收 SOP

适用于新增组件，以及修改样式、布局、动画、焦点和输入行为。一次验收应能从上游参考复现到本地结果，并能说明哪些状态和平台已经验证。

## 1. 确认参考和验收范围

1. 记录组件名、registry slug、变体、主题、目标平台和要验证的交互状态。默认使用 shadcn Base UI 与 Nova。记录上游 Git commit、示例路径、当前主题和状态。
2. 在 [vendor 说明](../vendor/README.md) 指定的 checkout 中，打开 `apps/v4/registry/bases/base/ui/<slug>.tsx`，再读 `apps/v4/examples/base/<slug>-demo.tsx` 或对应示例，以及 `apps/v4/registry/styles/style-nova.css` 或当前样式文件。核对 slot、依赖的 primitive、容器色、圆角、尺寸、状态选择器、进出场动画、键盘与关闭策略。可在 [shadcn Base 组件目录](https://ui.shadcn.com/docs/components/base) 运行同一示例。记录 checkout 的 `git -C vendor/shadcn-ui rev-parse HEAD`。
3. 有 Figma 设计时，记录文件与 frame 链接、版本或日期、component variant、主题和画板宽度。分别核对 auto layout、间距、字号与行高、颜色 token、边框、圆角和阴影，再查看状态与 prototype。以任务中明确批准的 Figma 差异为准，为改动注明覆盖了哪条上游默认值。遇到未确认的冲突，保留参考并标注待确认。没有设计稿时以固定版本的上游源码和示例为依据。
4. 对照前固定内容、字体、图标、语言、背景、视口、主题和输入方式。记下 Web 的 CSS px、缩放和设备像素比，以及 Android dp、Apple pt 和各自屏幕 scale。按逻辑尺寸裁切和对齐。保存原图，以便单独复核字体抗锯齿、平台原生控件、系统栏或滚动指示器的差异。

## 2. 设计组件与 slot

| 结构 | 实现要求 |
| --- | --- |
| Root | 管理展开、选择或拖动状态。为需要由调用端控制的状态提供值和回调。保证初始值、关闭、重开、禁用和动态数据变化行为清楚。 |
| Trigger | 适用于有展开或弹层行为的组件，独立负责触发、定位锚点、展开语义和关闭后的焦点归还。允许传入自定义按钮或标签，保留修饰符、自定义内容和可访问名称。 |
| Content | 负责内容布局、对齐、碰撞或翻转、焦点和滚动。弹层按行为明确外点、Escape、系统返回、点击选择和窗口失焦时的关闭策略。 |
| Item、Group、Label、Separator 等 | 按上游实际组合暴露所需 slot。每项支持适用的禁用、选中、分组标题、键盘跳过和辅助技术朗读。 |

独立 Button 等没有展开行为的控件直接暴露动作、样式与内容。Popover、Dialog、Menu、Select 优先保留 Root、Trigger、Content 的组合边界。复用现有 popup、焦点、主题和手势原语；新增共享能力前先检查已有调用。尽量维持已有签名、默认值和平台最低版本。

- Compose Kotlin 组件放在 `shadcn/shared/src/commonMain`，平台桥接放对应 source set，目录示例放在 `app/shared`。
- 原生 SwiftUI 放在 `shadcn/iosApp/Sources/ComposeFoundationSwiftUI`，验收 fixture 放在同模块的 `validation`。已有可用的原生语义和系统行为可以复用。
- 组件源码需单独安装时，更新 registry 的 Swift 支持文件或 Kotlin 依赖闭包。运行生成器，核对 slug、链接、安装路径和依赖文件。新增 catalog 条目要有可打开并可交互的示例。

## 3. 测试矩阵

| 类型 | 做法与验收 |
| --- | --- |
| 行为与语义 | 从真实入口打开组件。核对可访问名称、角色、状态、焦点顺序、禁用项跳过、回调次数及关闭后的焦点位置。测试典型内容、空值、长内容、窄屏溢出、RTL、系统字体缩放，以及同一实例实时切换主题。 |
| 像素回归 | 固定渲染环境和比较区域，覆盖相关状态，包括浅色、深色、焦点、按压、禁用、展开、选择、错误和加载。用已提交的基准比较当前输出，检查 expected、actual、diff。布局、边框、容器色和焦点环可直接像素核对。若现有测试允许容差，记录区域、阈值及原因。跨平台比较先核对逻辑尺寸、布局和颜色，平台文本差异单独记录。 |
| 动画 | 采集触发前、动画起点、中间帧、终点及稳定后的画面。Compose 对确定性动画使用 `mainClock.autoAdvance = false` 和 `advanceTimeBy`，也要测反向、取消、中断和减少动态效果。录屏比较以相同输入事件或明确的可见状态变化作为时间零点，保留原始帧时间。核对位移、透明度、持续时间、遮挡、状态回调以及手势期间的连续性。 |
| 移动端手势 | 在 Android 模拟器和适用的 iOS 模拟器验证真实触屏输入。根据组件覆盖短按、长按、横滑、纵向滚动、拖动、速度阈值、超出边界、取消、嵌套滚动、外点、系统返回和键盘弹出。检查窄屏、边缘锚点、系统安全区、RTL、键盘焦点与 TalkBack 或 VoiceOver。记录设备、系统、方向、按压时长和位移。 |
| 桌面与 Web | 根据组件验证鼠标悬停或移出、按键、Tab 和 Shift+Tab、方向键、Escape、焦点恢复、重新缩放，以及触控与鼠标入口差异。静态渲染只证明当前取样状态。 |

对拖动、碰撞和滚动定位，分别验证边界计算、给定状态的渲染和真实指针轨迹。只有产品确实支持的状态才需要相应测试，对不适用项写明原因。视觉变更先确认参考和变更范围，再更新相应基准。

堆叠 PR 合入父分支或改变目标分支后，可以复用同一文件树的原生验收记录。填入已验收提交和实际目标分支、PR 头的完整 SHA，再核对 Git 预计合并的文件树。

```sh
tested_tree=$(git rev-parse "${tested_commit}^{tree}") &&
merge_tree=$(git merge-tree --write-tree "$base_commit" "$head_commit") &&
test "$tested_tree" = "$merge_tree"
```

记录已验收运行、对比的两个文件树、用例范围、Xcode 和系统版本。截图还要核对实际读取的基准 PNG、相关元数据及对应的 shadcn 子模块图。文件树相同且验收输入一致时，可引用已有结果并省去额外的手动复测。GitHub 当前提交的必选检查和审批仍按仓库规则执行。

## 4. 从仓库根目录运行

### 跨平台视觉回归试点

GitHub Actions 的 **Component baselines** 在相关 PR 上采集 Button、Tabs、Popover 的深浅色截图。平台范围与动画工作流一致，覆盖 CMP Desktop、CMP Web、CMP Android、CMP iOS、独立 Jetpack Compose 和 SwiftUI iOS。各端用例以截图计划为准，CMP Desktop 的 Popover 仍采集展开态。CMP iOS 在 iPhone 模拟器渲染组件，独立 Jetpack Compose 在 Android 模拟器验证从 registry 安装的组件。缺少已审核基准的平台先生成截图，待发布后才进行像素比对。报告也收录 CMP JVM 的 Tabs 和 Popover 行为测试，以及 SwiftUI 的 Tabs 导航逻辑测试。设备交互、无障碍和动画按下文的方法验收。

CMP Desktop 的截图采集使用仓库内的 Geist 字体作为默认无衬线字体。工作流和本地采集由同一份 Fontconfig 配置选择字体。

[`shadcn/validation/plan.json`](../shadcn/validation/plan.json) 记录每个组件的 shadcn Base UI / Nova 源码版本和示例。日常回归和手动运行的默认模式 `update=no` 每个用例采集一遍，并与本次选定的基准做像素比较。手动选择 `review` 或 `publish` 时采集两遍，只有可复现的截图会成为候选图。对照上游示例审核候选图的内容、排版、主题和组件状态，并在 PR 上说明有意保留的平台差异。初始截图只覆盖当前 fixture 的状态。例如 Popover 展开态要单独验收。

审核通过的实际图提交到独立的 `csdog/compose-foundation-baselines` 仓库。目录按 Web 和移动端组织，各平台路径由 `plan.json` 的 `baseline.paths` 定义。文件名保留组件、变体、状态和深浅色。上游参考图存放在 [shadcn-baselines](https://github.com/csdog/shadcn-baselines)，通过基准仓库的 `shadcn/` 子模块锁定版本。本地对照上游截图时，用 `git clone --recurse-submodules` 初始化。

| 截图 | 试点路径 |
| --- | --- |
| 上游 shadcn 参考图 | `shadcn/button/button-variants-initial-light.png` |
| CMP Web | `web/button/button-variants-initial-light.png` |
| CMP Android | `mobile/cmp-android/button/button-variants-initial-light.png` |
| SwiftUI iOS | `mobile/swiftui/button/button-variants-initial-light.png` |
| Compose Desktop | `cmp-desktop/popover/popover-default-open-light.png` |

基准提交应记录用于采集的源码提交、上游示例、渲染环境和审核记录。默认读取基准仓库的 `main`，每次工作流只解析一次 SHA，各平台共用该提交。需要复跑历史版本时，可通过 `baseline.revision` 指定完整 SHA。本地报告也可直接读取基准 Git checkout 的 HEAD。私有基准仓库需要 Actions 能读它的 `COMPONENT_BASELINES_READ_TOKEN`。外部贡献者的 PR 无法读取该 secret，基准需要在允许读取它的工作流环境复验。

在本地核对 SwiftUI iOS 截图覆盖率，传入已检出的基准仓库。命令按计划统计截图路径、基准文件和上游参考，支持用 `--component command,theme` 限定组件。请检出要审计的已发布提交，命令统计的是本地 checkout 中的文件。上游子模块未初始化或版本不符时，截图参考显示为不可核对。命令无需 Pillow，也无需采集截图。

```sh
python3 shadcn/validation/swiftui_baseline_coverage.py --baselines "$baseline_checkout"
```

Actions 的 **Summary** 显示各平台的比对结论和所用基准 SHA。日常回归只有失败才上传生成的差异图。更新基准时从各平台的 `component-parity-candidates-*` 附件下载候选图，发布任务按平台写入基准目录。缺少原生基准的日常用例显示待验。手动启用 `require_baselines` 可让该情况报错。本地报告仍会生成 `report.md`、`failures.md` 和 `overview.png`。

手动运行 CI 时，把 `component` 设为 `popover` 即可只采集这一个组件。本地可用同一入口采集、比对、生成差异图和 Markdown 报告。以下例子使用 JDK 21、Xvfb 和 Pillow，从现有 CMP JVM fixture 采集 **展开态**，使用两个独立运行目录验证候选图。桌面采集会裁掉 Roborazzi 画布的透明区域。该 fixture 含触发器和弹层标题、描述，上游完整表单需要单独采集。

```sh
first=build/shadcn-audit/popover-first
second=build/shadcn-audit/popover-second
python3 shadcn/validation/report.py "$first" --run --update-baselines --platform cmp-desktop \
  --component popover --baselines build/component-baselines
python3 shadcn/validation/report.py "$second" --run --platform cmp-desktop \
  --component popover --baselines "$first/cmp-desktop/candidate" --try-candidate
```

先在 **Component baselines** 手动选择 `update=review` 采集候选图。下载各平台的 `component-parity-shadcn-review-*` 附件，在 `overview.png` 并排查看候选图与同变体、状态和主题的 shadcn 截图。`report.md` 提供原图和来源链接并标注缺少的参考图。索引有变动时，`component-parity-index-preview-*` 附件包含 Markdown 差异。审核通过后，可以在组件 PR 上添加 `publish:popover` 等标签，合入 `main` 后由工作流重拍并发布。使用 `publish:swiftui:popover` 只发布 iOS 基准，同时添加多个标签可以发布多个组件。也可以从 `main` 手动选择 `update=publish` 并指定审核过的范围。

全部采集平台通过检查后，发布任务下载本次候选图，将 PNG 和更新过的各端 `Index.md` 一起提交到基准仓库的 `main` 并输出 SHA。发布使用 `COMPONENT_BASELINES_WRITE_TOKEN`，该 secret 需要对基准仓库有 Contents 写权限。采用默认配置的新运行会读取这版基准。`--try-candidate` 只用于本地验证，报告会标明候选图仍待审核。

Popover 的上游参考图可以用固定版本的 shadcn 源码在本地预览中重拍。生成器用 Playwright 打开正式示例的弹层，按深浅色截图，并保存上游提交和浏览器等来源信息。对已有报告使用 `--report-only --shadcn-references <目录>`，保留原生比对结果并加入参考图。

```sh
references=build/shadcn-audit/popover-shadcn
node shadcn/validation/capture_shadcn_popover.mjs "$references"
python3 shadcn/validation/report.py "$second" --report-only --platform cmp-desktop \
  --component popover --try-candidate --shadcn-references "$references"
```

### Compose JVM 与 Android Preview 像素基线

```sh
./gradlew :shadcn:core:jvmTest --tests '*TableParityTest'
./gradlew :shadcn:core:verifyRoborazziJvm
./gradlew :app:androidApp:testScreenshotTestDefaultDebugTestSuite
```

确认视觉变化后，更新相应基准，复查新增、修改和删除的 PNG，再重跑校验。

```sh
./gradlew :shadcn:core:recordRoborazziJvm
./gradlew :shadcn:core:verifyRoborazziJvm
./gradlew :app:androidApp:updateScreenshotTestDefaultDebugTestSuite
./gradlew :app:androidApp:testScreenshotTestDefaultDebugTestSuite
```

### Android 模拟器

先启动专用模拟器，让 `ANDROID_SDK_ROOT` 指向本机 SDK，并将 `android_device` 设为 `adb devices` 显示的序列号。将下面的 `button` 换成待验组件，批量静态截图时去掉 `--only`。

```sh
audit=build/shadcn-audit/button
adb_bin="$ANDROID_SDK_ROOT/platform-tools/adb"
python3 shadcn/registry/build.py --output "$audit/registry"
./gradlew :app:androidApp:assembleDebug
"$adb_bin" -s "$android_device" install -r -t shadcn/androidApp/build/outputs/apk/debug/androidApp-debug.apk
python3 shadcn/androidApp/validation/verify_android_catalog.py \
  --adb "$adb_bin" --device "$android_device" --registry "$audit/registry/android/registry.json" \
  --output "$audit/android/catalog" --only button
python3 shadcn/androidApp/validation/verify_android_interactions.py \
  --adb "$adb_bin" --device "$android_device" --output "$audit/android/interaction" --only popover table-keys
```

已启用 TalkBack 的专用模拟器可以用 `verify_android_talkback.py` 运行真实手势并保存截图。完整选项通过 `--help` 查看。可复用的路由和判定条件见 [Android 逐项验收](android-registry-audit.md)。

### SwiftUI 静态截图

以下命令共用同一份 fixture。macOS 直接导出 PNG。iOS 编译独立测试应用，在已启动的模拟器中运行。把 `ios_device` 设为目标模拟器 UDID，只有一个设备启动时也可用 `booted`。

```sh
audit=build/shadcn-audit/swiftui
swiftui=shadcn/iosApp
python3 shadcn/registry/build.py --output "$audit/registry"
swift build --package-path "$swiftui"

xcrun swiftc -parse-as-library -swift-version 6 \
  "$swiftui"/Sources/ComposeFoundationSwiftUI/*.swift \
  "$swiftui"/validation/{AuditFixtures,RenderAudit}.swift -o "$audit/macos-render-audit"
"$audit/macos-render-audit" "$audit/registry/swiftui/registry.json" "$audit/macos"

audit_app="$audit/ComposeFoundationAudit.app"
bundle_id=com.toutiaoyan.compose.foundation.audit
mkdir -p "$audit/ios"
bash "$swiftui/validation/build_ios_audit_app.sh" "$audit_app"
cp "$audit/registry/swiftui/registry.json" "$audit_app/registry.json"
xcrun simctl install "$ios_device" "$audit_app"
xcrun simctl launch --terminate-running-process "$ios_device" "$bundle_id"
```

等新一轮输出目录中的 `result.txt` 出现 `PASS`，再复制本轮结果。重复运行时核对摘要更新时间。复验弹层或菜单展开后状态时，使用 [SwiftUI 逐项验收](swiftui-parity-audit.md) 中的对应启动参数和验证脚本。

```sh
sim_data="$(xcrun simctl get_app_container "$ios_device" "$bundle_id" data)"
cp "$sim_data"/Documents/ParityAudit/*.png "$sim_data/Documents/ParityAudit/result.txt" "$audit/ios/"
```

### SwiftUI VoiceOver 实测

将相同提交的验收应用安装到 iPhone 或 iPad 实机，启动对应夹具后开启系统 VoiceOver。桌面用例在 macOS 原生窗口开启 VoiceOver。模拟器上的辅助功能树、XCUITest 标签与状态、硬件键盘测试分别记录其检测结果。 [Apple VoiceOver 验收](https://developer.apple.com/documentation/accessibility/performing-accessibility-testing-for-your-app)

| 优先用例 | 原生检查 |
| --- | --- |
| `--tabs-interaction`、`--tabs-manual-interaction` | 左右扫动读取标签和选择状态。激活可用标签后读取对应面板。确认禁用项无法激活。 |
| `--menus-interaction`，并复验 `--menus-rtl` | 激活菜单，沿阅读方向访问分组和操作。选择后核对结果及关闭后的 VoiceOver 焦点。 |
| `--overlay-focus`、`--drawer-focus`、`--popover-focus` | 用 VoiceOver 激活触发器。核对打开后的首个读出对象、关闭动作和归焦。有模态语义的弹层打开时，背景内容不进入模态阅读顺序。 |
| `--choice-groups-interaction`、`--calendar-navigation` | 核对组标题、选中及禁用状态。实际搜索、选择、移除，核对月年切换与选中日期的读出。 |

在进度记录中关联源码提交、设备和系统、主题与阅读方向、动作、实际读出及焦点顺序。按逐项审计覆盖 registry 其余适用条目。

### 动画逐帧对照

[Animation baselines](../.github/workflows/animation-baselines.yml) 当前在六个平台采集 Sheet 入场（`sheet-open`）。[动画采集计划](../shadcn/validation/animation-plan.json) 定义采样间隔、关键帧和录屏容差。CI 对比触发前、入场中和稳定后的关键 PNG，并检查画面进入稳定态的时间。

| 平台 | 采集方式 |
| --- | --- |
| Compose Desktop（`cmp-desktop`） | JVM 测试触发打开按钮，用 Compose 测试时钟每 16 ms 采一帧。 |
| Compose Web（`cmp-web`） | Playwright 在 Wasm Catalog 中点击触发器，推进浏览器时钟并逐帧截图。 |
| Compose Android（`cmp-android`） | 在 Android 模拟器运行 Compose Multiplatform 的设备测试，用 Compose 测试时钟逐帧截图。 |
| Jetpack Compose（`jetpack-compose`） | 将 registry 生成的 Sheet 装入独立 Android 测试应用，用同一个设备测试和测试时钟逐帧截图。 |
| Compose iOS（`cmp-ios`） | 在 iPhone 模拟器的 Compose 软件渲染场景里点击实际 Sheet 触发器，按指定时间渲染 PNG。可另录原生窗口供评审。 |
| SwiftUI iOS（`swiftui-ios`） | 录制 iPhone 模拟器上的 SwiftUI 验收应用，按触发标记取帧。 |

从仓库根目录执行目标平台的采集命令。比对和 iOS 取帧使用 Python，需安装 `Pillow==11.3.0`。

```sh
output=build/animation-candidates

# Compose Desktop
./gradlew :shadcn:core:jvmTest --tests '*SheetAnimationBaselineTest' --rerun
mkdir -p "$output/cmp-desktop/sheet-open"
cp -r shadcn/shared/build/reports/animation-baselines/cmp-desktop/sheet-open/actual \
  "$output/cmp-desktop/sheet-open/"

# Compose Web（Node.js 24，使用 CI 同版 Playwright）
./gradlew :app:webApp:wasmJsBrowserDistribution
playwright_dir="$(mktemp -d)"
npm install --prefix "$playwright_dir" --no-save playwright@1.62.1
"$playwright_dir/node_modules/.bin/playwright" install chromium
PLAYWRIGHT_MODULE="$playwright_dir/node_modules/playwright/index.mjs" \
  node scripts/verify_component_browser.mjs --slug sheet --title Sheet --animation sheet-open \
  --output "$output/cmp-web/sheet-open/actual"

# Android（启动专用的 API 35 Google APIs Pixel 7 模拟器，设置 ANDROID_SERIAL）
bash shadcn/validation/capture_sheet_android.sh cmp-android "$output"
bash shadcn/validation/capture_sheet_android.sh jetpack-compose "$output"

# iOS（macOS，Xcode 26.2、iOS 26.2 模拟器运行时、ffmpeg）
bash shadcn/validation/capture_sheet_ios.sh cmp-ios "$output"
bash shadcn/validation/capture_sheet_ios.sh swiftui-ios "$output"
# Compose iOS 原生实录使用独立目录供评审
bash shadcn/validation/capture_sheet_ios.sh cmp-ios "$output/recorded-review" --recording
```

将 `platform` 设为表中的平台标识，`baseline_checkout` 指向已检出的基准仓库。各平台统一使用以下命令比对。

```sh
python3 shadcn/validation/animation_baseline.py "$platform" sheet-open --strict --gif \
  --baselines "$baseline_checkout/animations" --output "$output"
```

在 **Animation baselines** 手动选择 `review=true`，可用 `platform` 限定范围。每个平台独立采集两次并做严格比对，通过后才上传 `animation-candidate-*` 供审核和发布。SwiftUI iOS Review 会保留两次原始录屏。回归失败时查看 `animation-diffs-*`，复拍不一致时查看 `animation-review-diffs-*`。其中的 `comparison.gif` 同步播放两组画面，并标出差异像素最多的帧。

iOS 先预热同一个 Sheet，再录制从关闭到展开的过程。采样读取原始视频帧的呈现时间戳。0 毫秒使用触发时实际显示的帧，之后的每个采样点使用当时显示的帧。SwiftUI 用面板首次出现的标记对齐，Compose iOS 用打开状态的标记对齐。从触发前一帧到稳定展开的录屏间隔上限为 64 毫秒，超过时仅重试采集，SwiftUI iOS 最多采集五次，Compose iOS 实录最多采集三次。生成候选图前确认录屏同时包含关闭、展开中间帧和稳定展开态。先独立复拍核对，再走基准发布。

SwiftUI Sheet 中间帧按现有时间窗比对。相邻可用帧若恰好跨过基准的面板位置，先检查跨越发生在时间窗内，再对齐面板边缘，比对移动的面板及静止的遮罩。端点继续直接比对像素，使用相同的颜色阈值、差异像素预算和稳定时间容差。

#### 发布动画基准

审核候选帧后，在 PR 合入 `main` 前添加 `publish:sheet`，即可在合入时发布六个平台的 Sheet 入场动画。仅发布 SwiftUI iOS 动画时，添加 `publish:swiftui:sheet`。同时添加这两个标签时，按六个平台发布一次。也可以同时添加其他组件的截图发布标签，所选截图和动画都校验通过后写入同一个基准提交。

手动发布时，在源仓库的 `main` 运行 [Component baselines](../.github/workflows/component-baselines.yml)，选择 `update=publish`。保持 `platform=all`，`component` 留空时发布试点 UI 截图和六个平台的 Sheet 入场动画，填 `sheet` 时只发布 Sheet 入场动画。选择截图组件或单个截图平台时，按所选范围发布 UI 截图。发布提交记录采集源码 SHA 和 Actions run，Actions Summary 提供基准提交链接。

UI 截图和动画帧发布到同一个 [csdog/compose-foundation-baselines](https://github.com/csdog/compose-foundation-baselines) 仓库的 `main`。动画使用 `animations/<platform>/<component>/<case>/<frame>.png`，其中 `platform` 使用上表标识，`component` 使用动画采集计划中的组件名，`case` 使用用例名，例如 `sheet-open`。比对优先使用新目录，只有新目录不存在时才读取旧的 `animations/<platform>/<case>/`。

| 文件示例 | 含义 |
| --- | --- |
| `animations/cmp-web/sheet/sheet-open/before.png` | 触发前一帧。 |
| `animations/cmp-web/sheet/sheet-open/000.png` | 触发时刻，记为 0 ms。 |
| `animations/cmp-web/sheet/sheet-open/016.png` | 触发后 16 ms。时间以毫秒命名，至少三位，左侧补零。 |
| `animations/swiftui-ios/sheet/sheet-open/768.png` | SwiftUI iOS 录屏用例的最后一个采样点。当前测试时钟用例采到 480 ms，iOS 录屏用例采到 768 ms。 |

发布完整的 PNG 帧序列。候选目录 `actual/` 中的帧直接存入用例目录。并排 GIF、差异图和录屏保存在评审产物中。

各平台也可以导入实录做评审。先以同样的视口、主题和 Reduce Motion 设置录制基准与候选，记录触发时间，保留触发前的画面和稳定态。在下面的 iOS 示例中，`baseline_trigger_ms` 和 `candidate_trigger_ms` 分别是两段录屏内的触发时间。将经过评审的基准帧放入参考目录，再生成并排 GIF。

```sh
python3 shadcn/validation/animation_baseline.py swiftui-ios sheet-open --capture-only \
  --video "$baseline_video" --trigger-ms "$baseline_trigger_ms" --output "$audit/reference-capture"
mkdir -p "$audit/baselines/swiftui-ios/sheet/sheet-open"
cp "$audit/reference-capture/swiftui-ios/sheet-open/actual/"*.png "$audit/baselines/swiftui-ios/sheet/sheet-open/"
python3 shadcn/validation/animation_baseline.py swiftui-ios sheet-open --gif \
  --video "$candidate_video" --trigger-ms "$candidate_trigger_ms" \
  --baselines "$audit/baselines" --output "$audit/candidate"
```

用测试框架的可控时钟生成确定性截图。真实手势的 SwiftUI 实录可以用 `xcrun simctl io "$ios_device" recordVideo "$audit/ios/gesture.mov"` 开始录屏，操作后按 Ctrl+C 停止。在同一操作路径采集 Web 基准。若使用外部输入驱动，记录实际注入时刻，保留按住和松手两段。以下命令逐帧导出并保存时间轴。Android 可以用 `adb shell screenrecord` 加 `adb pull` 取得同类实录。

```sh
mkdir -p "$audit/ios/frames"
ffmpeg -i "$audit/ios/gesture.mov" -fps_mode passthrough "$audit/ios/frames/%05d.png"
ffprobe -v error -select_streams v:0 -show_frames -show_entries frame=best_effort_timestamp_time \
  -of csv=p=0 "$audit/ios/gesture.mov" > "$audit/ios/frame-times.csv"
```

### SwiftUI PR 复审核对

使用已登录的 GitHub CLI 查询当前提交、目标分支、测试合并提交和检查。可以一次查看多个堆叠 PR。

```sh
python3 scripts/verify_swiftui_pr_state.py 47 50 83 84 88
```

通过 `decisionsOnCurrentHead` 的链接核对正式批准是否覆盖目标分支。用 `checkLinksOutsideSuccess` 查阅未成功的检查。针对 `NEUTRAL` 检查，查看摘要和行内评论。针对 `SKIPPED` 检查，核对跳过原因和覆盖范围。`mergeTestMatchesCurrentRefs` 只核对当前合并预览的父提交。实际验收所用的源码要看对应作业的检出记录。若该值为 false，比较作业测试文件树与当前预计合入文件树。若报告标记历史记录或检查已截断，继续读取完整记录。合并与基准发布按仓库已有的审核规则执行。

## 5. 图像与验收结论存放

| 内容 | 位置 |
| --- | --- |
| Compose JVM 测试源码与提交基准 | `shadcn/shared/src/jvmTest/`，基准放 `shadcn/shared/src/jvmTest/snapshots/` |
| Android Preview 测试源码与提交基准 | `shadcn/androidApp/src/screenshotTest/`，基准放 `shadcn/androidApp/src/screenshotTestDefaultDebug/reference/` |
| 工具生成的结果与差异报告 | 对应 Gradle 模块的 `build/reports/` |
| 本轮参考原图、实际截图、diff、视频、帧与无障碍树 | `build/shadcn-audit/<slug-or-run>/{reference,web,android,ios,macos}/`，按主题、变体、状态命名 |
| 可追溯的验收结论 | 更新 [Android 审计](android-registry-audit.md) 或 [SwiftUI 审计](swiftui-parity-audit.md)，写清命令、设备和系统、参考版本、已验证的状态及待验项 |

仓库提交可复现的测试和经审核的像素基准。录屏、模拟器临时截图、批量报告，以及带访问限制的 Figma 文件留在适用的本地产物目录或 CI artifact。
