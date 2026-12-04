# AGENTS.md — Compose Foundation

Compose Foundation implements shadcn-style components in Compose Multiplatform and native SwiftUI. Read `docs/shadcn-component-sop.md` before adding a component or changing its API, appearance, motion, or input behavior. Paths in these instructions are relative to the repository root.

## Where to work

| Directory | Responsibility |
| --- | --- |
| `shadcn/shared/` | Published Compose Multiplatform library. Kotlin components live in `src/commonMain`. Android, iOS, desktop, and web integrations use their corresponding source sets. |
| `shadcn/androidApp/` | Android catalog host and Android screenshot, input, and TalkBack validation. Catalog screens and examples are shared with the other Compose hosts. |
| `shadcn/iosApp/` | Standalone Swift Package, SwiftUI audit app, macOS renderer, and platform interaction checks. The package supports iOS 14 and macOS 11. |
| `shadcn/registry/` | Source registry generator for Compose Multiplatform, standalone Jetpack Compose, and SwiftUI. |
| `app/shared/` | Shared Compose catalog, routes, component docs, and executable examples. |
| `app/iosApp/`, `app/desktopApp/`, `app/webApp/` | Compose catalog entry points for iOS, desktop, and web. |
| `tailwind/core/` | Color, spacing, layout, and styling utilities used by the Compose library. |

The Gradle project paths `:shadcn:core` and `:app:androidApp` point to the relocated directories. Keep the published artifacts `com.toutiaoyan.compose:ui`, `com.toutiaoyan.compose:tailwind`, the `ComposeFoundationSwiftUI` Swift product, and existing registry item names and URLs stable. Check existing callers and platform minimums when editing an API. A public signature change for a `Shadcn*` component or a public sealed style variant requires the appropriate version bump.

## Component conventions

- Use Base UI with Nova as the default parity reference. Pin the shadcn commit and read both the component wrapper and its theme CSS. Record approved Figma frame/version references for product-specific overrides.
- Apply shadcn sizing tokens numerically in logical units. A reference value of 16 CSS px maps to 16 dp in Compose and 16 pt in SwiftUI. Normalize screen scale when comparing images.
- Use existing theme and style tokens. Prefer matching `TwColors` values, then the existing OKLCH conversion. Preserve container-specific color roles and live theme switching. Follow neighboring components for variant resolution, `rememberTheme`, and caller style overrides.
- Match shadcn's component semantics, including state transitions, token roles and formulas, focus, keyboard behavior, and accessibility. Preserve logical start/end layout and platform input conventions. Keep Material dependencies out of the Compose component library.
- Do not hardcode a color, alpha, size, or platform-specific override solely to match pixels in a shadcn screenshot. Keep the upstream token formula responsive to theme and caller overrides. When equivalent semantics render differently, verify the cause and record the example, measured values, and decision in the alignment plan. Platform pixel regression still compares against the approved baseline for that platform.
- For SwiftUI, track scope, acceptance criteria, and rendering exceptions in [the alignment plan](../docs/swiftui-parity-plan.md). Update [the progress record](../docs/swiftui-parity-progress.md) when implementation, verification, or publication status changes. Link the exact commit, test run, or report that supports the update.
- Use the Compose public component or slot spelling for new SwiftUI APIs, such as `SheetTrigger` and `InputOTP`. Put names shared with Apple frameworks in `Shadcn`, such as `Shadcn.Button` and `Shadcn.Calendar`. Use the Compose-aligned SwiftUI entry points and keep registry slugs and source paths stable.
- Document composed slots, controlled state, focus, dismissal, and gestures where applicable. Include a working catalog example. `ComponentDetailScreen` already renders the first example in Preview & Code.
- Keep platform integrations in their source sets and use shared logic for behavior common to multiple targets. For standalone Android export, keep `expect` declarations in dedicated files and supply the matching Android actuals.
- Run the owning regression tests. Record and verify Roborazzi baselines after Compose visual changes, then review the image diffs before staging. Put run evidence in `build/shadcn-audit/` and durable findings in the corresponding audit record.

## Screenshot review and baseline publication

Render parity screenshots with the component's production preset and token resolution. Use the upstream example's content, state, and viewport. Keep any sampled web-to-native color difference visible in Review. An explicitly custom-theme example should use the documented public override for that example. When porting an existing audit fixture, review its palette setup as well as component code.

`shadcn/validation/plan.json` defines the capture cases, platform paths, and upstream source revision. [compose-foundation-baselines](https://github.com/csdog/compose-foundation-baselines) stores the platform PNGs and pins [shadcn-baselines](https://github.com/csdog/shadcn-baselines) as its `shadcn/` submodule. Initialize that submodule when reviewing against upstream shadcn reference images. Match upstream references by component, variant, state, and light or dark theme. A component with a `platforms` array is captured only on those platforms. Omit the array for a component supported by all automated platforms. Each Actions run resolves one baseline commit for all platforms. Use `baseline.revision` to pin a specific commit, or leave it unset to resolve the baseline repository's `main`.

Use the **Component baselines** workflow in `compose-foundation` (`.github/workflows/component-baselines.yml`).

- **Daily regression (`update=no`)** captures each case once and compares it against the approved PNG for the same platform. Failed capture jobs upload any generated diff PNGs. Missing native baselines are pending unless `require_baselines` is enabled. On automatic PRs, screenshot and animation jobs use the SwiftUI iOS scope when the tested merge changes only SwiftUI sources, fixtures, or its capture cases. Shared changes and an unverifiable merge diff keep the full matrix. SwiftUI macOS checks still run, and manual Review and Publish use their configured scope.
- **Review (`update=review`)** captures each case twice. Download reproducible candidates from `component-parity-candidates-*`. In `component-parity-shadcn-review-*`, open `overview.png` to compare candidate and upstream images side by side. `report.md` links the originals and provenance and marks missing references. The report also records any comparison against the previous native baseline. When the platform index changes, `component-parity-index-preview-*` contains the Markdown patch. Review artifacts are retained for seven days.
- **Publish (`update=publish`)** is manually triggered by the maintainer from the source repository's `main` after review and merge. Select the same component scope. With an empty scope, the workflow recaptures screenshots and the planned Sheet animation. It uses `COMPONENT_BASELINES_WRITE_TOKEN` to commit validated PNGs and updated screenshot indexes to the baseline repository. The Actions summary records the new baseline commit. Use the PR and review flow for proposed changes.

To publish from a PR, review the screenshots and add `publish:<component>` before merging into `main`. For SwiftUI iOS only, add `publish:swiftui:<component>`. Use component slugs from `shadcn/validation/plan.json`, such as `publish:popover` and `publish:swiftui:tabs`. GitHub Actions reads the labels from the merged PR event, deduplicates their scopes, and captures each selected case twice from the commit that landed on `main`. A merged PR without publication labels skips capture and publication. Find the result in **Actions → Component baselines** for the PR merge.

Use the Actions UI to pick the branch, component, and platform. Enter one component or comma-separated slugs such as `button,tabs`. Choose `swiftui-ios` to review or publish iOS screenshots alone. To run the same scope from the CLI, add `-f platform=swiftui-ios`. You can dispatch a review with `gh workflow run component-baselines.yml --ref "$review_ref" -f update=review -f component=popover`. Set `review_ref` to the PR branch. Omit `component` to run every case currently in the plan. Find the run with `gh run list --workflow component-baselines.yml`, then use `gh run watch` and `gh run download` with its run ID.

Before publishing, verify the downloaded Review archive against the plan from the run's exact source SHA. The strict check requires both captures for every selected case and appearance, then compares each pair with the existing pixel comparator. Repeat `--component` for a batched Review. Use `--require-shadcn` for cases with fixed upstream references. Confirm the capture and report workflows passed for the same source SHA.

```sh
review_plan="$(mktemp)"
git show "${review_sha}:shadcn/validation/plan.json" > "$review_plan"
python3 shadcn/validation/verify_review_archive.py review.zip --plan "$review_plan" \
  --component popover --require-planned-cases --require-shadcn
```

## Animation baseline review and publication

`shadcn/validation/animation-plan.json` defines the platform identifiers, sampling interval, capture window, and keyframes. Match platform, component, interaction, theme, viewport, scale, runtime, and motion accessibility setting across captures. Start from the same state and define time zero at the same input event. For gestures, record press, release, and interruption timestamps when they affect the result. Verify Reduce Motion behavior in its own case.

| Platform | Capture path |
| --- | --- |
| Compose Desktop (`cmp-desktop`) | Use the Compose test clock with auto-advance disabled. The Sheet opening case runs in JVM CI. |
| Compose Web (`cmp-web`) | Build the Wasm catalog and use `scripts/verify_component_browser.mjs --slug sheet --title Sheet --animation sheet-open --output <dir>` with Playwright and the Chromium version recorded in the baseline. Playwright freezes the browser clock and advances it by the sampling interval. |
| Compose Android / Jetpack Compose (`cmp-android`, `jetpack-compose`) | Use `capture_sheet_android.sh` on the pinned emulator. The Jetpack Compose run installs the generated Sheet registry item in an Android-only fixture. Both tests use the Compose test clock. |
| Compose iOS (`cmp-ios`) | Use `capture_sheet_ios.sh` with the pinned iPhone simulator. An offscreen Compose scene drives the production Sheet at fixed frame times. Pass `--recording` with a separate output root to review presentation in the native window. |
| SwiftUI iOS (`swiftui-ios`) | Use `capture_sheet_ios.sh` with the pinned iPhone simulator. The native fixture marks the presentation trigger in the recording. The comparer crops the marker and uses the recording tolerances in the animation plan. |

- **Regression** compares a platform's captured keyframe PNGs with its approved PNGs. Use `--strict` to gate on keyframe differences and changes in the first stable sample. Test-clock captures use exact comparison. Simulator captures use the tolerance recorded in the plan. Use device performance metrics separately for playback hitches.
- **Review** captures the same case twice before proposing a new deterministic baseline. Inspect the PNG diffs and synchronized `comparison.gif`. The GIF labels elapsed time and the frame with the most changed pixels. Record the source SHA, fixture and interaction, viewport and scale, runtime, appearance, and trigger timestamp for recordings. Save evidence under `build/shadcn-audit/` or the CI artifacts.
- **Publish** from a reviewed PR by adding `publish:sheet` for all six platforms or `publish:swiftui:sheet` for SwiftUI iOS before merging into `main`. The workflow captures animations from the merge commit. For manual publication, run **Component baselines** on `main` with `update=publish` and `platform=all`. Select `component=sheet` for the animation only, or leave it empty to include screenshots. The workflow validates the complete PNG sequence for each selected platform and writes the frames to `animations/<platform>/<component>/<case>/` in [compose-foundation-baselines](https://github.com/csdog/compose-foundation-baselines). The commit records the source SHA and capture run. See the [animation SOP](../docs/shadcn-component-sop.md#发布动画基准) for frame names and paths.

The **Animation baselines** workflow captures and compares every platform listed in the animation plan on a PR using one pinned reference commit. It uploads candidate PNGs before checking for missing reference frames or pixel mismatches. The aggregate **All platform animation baselines** check requires all six jobs to pass. Dispatch with `review=true` to capture candidates for baseline review.

Use `shadcn/validation/animation_baseline.py` with the platform and case from the animation plan. It reads candidate frames from `<output>/<platform>/<case>/actual/` and reference frames from `<baselines>/<platform>/<component>/<case>/`. A recorded capture additionally takes `--video <file> --trigger-ms <timestamp>`. Add `--capture-only` to extract frames for a proposed baseline or `--gif` to generate the review GIF even when the frames match. See [the local animation commands](docs/shadcn-component-sop.md#动画逐帧对照).

## Local screenshots and diffs

- **SwiftUI iOS** uses macOS, Xcode, `xcrun swiftc`, and `xcrun simctl`. The capture script builds the audit app and manages a temporary iPhone 17 Pro simulator with the iOS 26.2 runtime. Check the active Xcode and installed runtimes with `xcodebuild -version` and `xcrun simctl list runtimes`. For manual keyboard, focus, and dismissal checks, use the Simulator app and the recipes in `docs/swiftui-parity-audit.md`. From Linux, use the workflow's macOS runner for iOS Simulator coverage.
- **Compose Web** uses Node.js, Playwright, and Chromium. The capture adapter takes the installed Playwright entry point via `PLAYWRIGHT_MODULE`. **Compose Android** uses the catalog APK, an Android emulator, and `adb` with `ANDROID_SERIAL` set to the target device. Follow the matrix setup in the workflow for reproducible runs.

Use `report.py` to capture, compare, and build reports. Install `Pillow==11.3.0` in your Python environment. This example runs a SwiftUI iOS regression on macOS against a baseline checkout.

```sh
mkdir -p build/shadcn-audit
baseline_checkout="$(mktemp -d "$PWD/build/shadcn-audit/baselines.XXXXXX")"
git clone --recurse-submodules https://github.com/csdog/compose-foundation-baselines.git "$baseline_checkout"
audit="$(mktemp -d "$PWD/build/shadcn-audit/ios-popover.XXXXXX")"
python3 shadcn/validation/report.py "$audit" --run --platform swiftui-ios \
  --component popover --baselines "$baseline_checkout"
```

Open `report.md`, `failures.md`, or `overview.png` in the output directory. Native pixel differences are under the platform's `diff/` directory. Add `--update-baselines` with a fresh output directory to capture a local candidate pair. Use `--report-only --shadcn-references "$baseline_checkout"` with the same platform and component to refresh a saved report's upstream references without recapturing. See `docs/shadcn-component-sop.md` for candidate replay and upstream capture commands.

## Commands

Run from the repository root. Use the available Gradle runner skill for agent-initiated Gradle checks.

| Check | Command |
| --- | --- |
| Compose JVM regressions | `./gradlew :shadcn:core:jvmTest` |
| Compose pixel baselines | `./gradlew :shadcn:core:recordRoborazziJvm`, then `./gradlew :shadcn:core:verifyRoborazziJvm` |
| Android catalog APK | `./gradlew :app:androidApp:assembleDebug` |
| SwiftUI package | `swift build --package-path shadcn/iosApp` |
| Source registries | `python3 shadcn/registry/build.py` |

Use `docs/android-registry-audit.md` and `docs/swiftui-parity-audit.md` for current evidence and remaining cases. See `vendor/README.md` for obtaining the upstream source and Git history for earlier decisions.
