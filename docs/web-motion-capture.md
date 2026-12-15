# Web 真实动效逐帧对照

组件基准工作流使用 Playwright 时钟，按固定步长采集 Sheet。排查实际浏览器的事件交付、等待和合成行为时，可以单独运行 `capture_web_motion_pair.mjs`。它对两个网页分别执行一次真实的鼠标点击或键盘输入，并保留 Chromium 实际渲染的 PNG。该命令只写指定的本地输出目录。

## 运行 Sheet 示例

在仓库根目录启动 Compose Web 开发服务器。使用命令输出的端口，确认本地 `/sheet` 页面可以打开。

```sh
./gradlew :app:webApp:wasmJsBrowserDevelopmentRun
```

在另一个终端安装与现有 Web 采集相同版本的 Playwright，并准备本次对照配置。

```sh
browser_tools="$(mktemp -d)"
npm install --prefix "$browser_tools" --no-save playwright@1.62.1
"$browser_tools/node_modules/.bin/playwright" install chromium
export PLAYWRIGHT_MODULE="$browser_tools/node_modules/playwright/index.mjs"
mkdir -p build/web-motion
cat > build/web-motion/sheet.json <<'JSON'
{
  "viewport": {"width": 1440, "height": 1000},
  "clip": {"x": 800, "y": 0, "width": 640, "height": 600},
  "theme": "light",
  "reducedMotion": "no-preference",
  "captureMode": "surface",
  "durationMs": 600,
  "local": {
    "url": "http://localhost:8080/sheet",
    "canvasInput": true,
    "localStorage": {"compose-foundation.theme": "light"},
    "trigger": {"role": "button", "name": "Open", "index": 0},
    "action": "click",
    "expect": {"role": "button", "name": "Save changes", "index": 0}
  },
  "reference": {
    "url": "https://ui.shadcn.com/examples/base/sheet-demo",
    "trigger": {"role": "button", "name": "Open"},
    "action": "click",
    "expect": {"role": "button", "name": "Save changes"}
  }
}
JSON
node scripts/capture_web_motion_pair.mjs build/web-motion/sheet.json \
  "build/web-motion/sheet-$(date +%Y%m%d-%H%M%S)"
```

两个目标可以是本地或 HTTPS 页面。定位器支持 `role` 和精确的 `name`，也可以用 `selector`。多个匹配项可用从 0 起算的 `index` 指明。对于 Compose Wasm 这类用语义元素来定位、由画布接收指针事件的页面，设置 `canvasInput: true`。异步页面可以用 `ready` 指定加载完成后的可见元素。对话框关闭等用例可先用 `setupClicks` 数组打开面板，再用 `"action": "press", "key": "Escape"` 记录关闭过程，给 `expect` 加 `"state": "hidden"` 验证关闭。可用 `clip` 缩小两个 `surface` 样本的共同区域，保留完整的网页布局。覆盖深色和系统减少动态效果时，另开一次采集并使用相应配置。可用 `PLAYWRIGHT_EXECUTABLE_PATH` 指定已安装的 Chromium。需要精确来源时，将受控的固定版本部署地址写入配置。上游官网示例的部署版本可能变化。

## 阅读结果

打开输出目录中的 `comparison.html`，拖动同一时间轴查看两边最近采到的一张帧。时间零点是页面收到的可信 `pointerdown` 或 `keydown`。`surface` 模式重复读取浏览器表面像素，在图上标示每次请求与结束的实际时间区间；适用于 Compose Wasm canvas。`screencast` 模式记录 Chromium 发出的合成帧及交换时间，可用于 DOM 动效。画布或静止画面可能不产生 screencast 帧。两种模式都保留实际 PNG，采样密度随浏览器及机器负载变化。

用 `trace.json` 核对浏览器版本、视口、事件顺序和采样间隔。`after.png` 是观测窗口结束后的单独截图。两端分别使用同一浏览器实例和相同采集模式。

录制目标的设置和操作限定在配置的顶层页面来源。报告保存页面来源、路径与场景配置的 SHA-256，省略网址查询参数及片段。保留运行用的原始场景，以便核对预设参数。录制共享时应先检查页面显示的内容。
