#!/usr/bin/env bash
set -euo pipefail

platform="${1:?Pass the platform name}"
output="${2:?Pass an absolute artifact directory}"
shift 2
passes=(actual)
update=false
if [[ "${1:-}" == --update-baselines ]]; then
  passes+=(repeat)
  update=true
  shift
fi
swiftui=shadcn/iosApp
plan=shadcn/validation/plan.json
components=()
while IFS= read -r component; do
  components+=("$component")
done < <(python3 -c 'import json, sys; print(*(sys.argv[2:] or json.load(open(sys.argv[1]))["components"]), sep="\n")' "$plan" "$@")

mkdir -p "$output"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

case "$platform" in
  cmp-web)
    node --version
    printf 'Playwright %s\n' "${PLAYWRIGHT_MODULE:?Set PLAYWRIGHT_MODULE to the installed Playwright entry point}"
    ;;
  cmp-desktop)
    mkdir "$work/desktop-fonts"
    cp app/shared/src/commonMain/composeResources/font/geist_{regular,medium,semibold,bold}.ttf "$work/desktop-fonts/"
    cp shadcn/validation/desktop-fonts.conf "$work/fonts.conf"
    catalog_tests=()
    popover_test=false
    for component in "${components[@]}"; do
      case "$component" in
        button|tabs) catalog_tests+=(--tests "*ComponentBaselineCaptureTest.$component*") ;;
        popover) popover_test=true ;;
        *) echo "No CMP Desktop capture for $component" >&2; exit 2 ;;
      esac
    done
    desktop_tasks=()
    if (( "${#catalog_tests[@]}" )); then
      desktop_tasks+=(:app:shared:jvmTest "${catalog_tests[@]}" --rerun)
    fi
    if [[ "$popover_test" == true ]]; then
      desktop_tasks+=(:shadcn:core:jvmTest --tests '*PopoverNovaScreenshotTest' --rerun)
    fi
    ;;
  cmp-ios)
    exec bash shadcn/validation/capture_component_ios.sh "$output" "$update" "${components[@]}"
    ;;
  jetpack-compose)
    exec bash shadcn/validation/capture_jetpack_screenshots.sh "$output" "$update" "${components[@]}"
    ;;
  cmp-android)
    android_device="${ANDROID_SERIAL:?Set ANDROID_SERIAL to the running CMP simulator}"
    adb -s "$android_device" shell getprop ro.build.fingerprint
    adb -s "$android_device" shell dumpsys window displays > "$work/android-displays.txt"
    python3 shadcn/registry/build.py --output "$work/registry"
    ;;
  swiftui-ios)
    xcodebuild -version
    sw_vers
    python3 shadcn/registry/build.py --output "$work/registry"
    registry="$work/registry/swiftui/registry.json"
    ;;
  *) echo "No capture adapter for $platform" >&2; exit 2 ;;
esac

if [[ "$platform" == swiftui-ios ]]; then
  app="$work/ComposeFoundationAudit.app"
  bundle=com.toutiaoyan.compose.foundation.audit
  mkdir "$app"
  cp "$registry" "$app/registry.json"
  cp app/shared/src/commonMain/composeResources/font/geist_{medium,regular}.ttf "$app/"
  if [[ " ${components[*]} " == *" resizable "* ]]; then
    cp app/shared/src/commonMain/composeResources/font/geist_semibold.ttf "$app/"
  fi
  if [[ " ${components[*]} " == *" scroll-area "* ]]; then
    cp app/shared/src/commonMain/composeResources/drawable/scroll_area_art_{0,1,2}.jpg "$app/"
  fi
  cp "$plan" "$app/parity-plan.json"
  bash "$swiftui/validation/build_ios_audit_app.sh" "$app"
fi

capture_status=0
capture_ios_group() {
  local type="com.apple.CoreSimulator.SimDeviceType.$1"
  shift
  local runtime='com.apple.CoreSimulator.SimRuntime.iOS-26-2'
  local pass container mobile_output attempt image launch pid stderr
  device="$(xcrun simctl create 'Compose Foundation screenshots' "$type" "$runtime")"
  printf '%s %s\n' "$runtime" "$type"
  xcrun simctl boot "$device"
  xcrun simctl bootstatus "$device" -b
  xcrun simctl status_bar "$device" override --time '9:41' --dataNetwork wifi \
    --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 \
    --batteryState discharging --batteryLevel 100
  xcrun simctl spawn "$device" defaults write com.apple.Accessibility ReduceMotionEnabled -bool YES
  xcrun simctl install "$device" "$app"
  container="$(xcrun simctl get_app_container "$device" "$bundle" data)"
  mobile_output="$container/Documents/ParityAudit"
  printf 'SwiftUI capture on %s for %s\n' "$type" "$*"
  for pass in "${passes[@]}"; do
    mkdir -p "$work/$pass"
    rm -rf "$mobile_output"
    stderr="$work/$pass-$type.stderr.log"
    launch="$(xcrun simctl launch --terminate-running-process "--stderr=$stderr" "$device" "$bundle" \
      -AppleLanguages '(en)' -AppleLocale en_US "$@")"
    printf '%s\n' "$launch"
    pid="${launch#"$bundle: "}"
    for ((attempt = 0; attempt < 180; attempt++)); do
      [[ ! -s "$mobile_output/result.txt" ]] || break
      if [[ "$pid" =~ ^[1-9][0-9]*$ ]] && ! kill -0 "$pid" 2>/dev/null; then
        printf 'iOS %s audit process %s exited before reporting a result\n' "$pass" "$pid" >&2
        break
      fi
      sleep 1
    done
    if [[ ! -s "$mobile_output/result.txt" ]] || ! grep '^PASS ' "$mobile_output/result.txt"; then
      if [[ -f "$mobile_output/result.txt" ]]; then
        cat "$mobile_output/result.txt" >&2
      else
        printf 'iOS %s capture did not finish on %s for %s\n' "$pass" "$type" "$*" >&2
      fi
      if [[ -s "$mobile_output/progress.txt" ]]; then
        printf 'Last audit step: %s\n' "$(cat "$mobile_output/progress.txt")" >&2
      fi
      if [[ -s "$stderr" ]]; then
        printf 'Audit app stderr (last 30 lines):\n' >&2
        tail -n 30 "$stderr" >&2
      fi
      for image in "$mobile_output"/*.png; do
        [[ -f "$image" ]] || continue
        cp "$image" "$work/$pass/"
      done
      capture_status=1
      break
    fi
    printf '%s\n' "$(cat "$mobile_output/result.txt")" >> "$output/$pass-render.txt"
    cp "$mobile_output"/*.png "$work/$pass/"
  done
  xcrun simctl shutdown "$device"
  xcrun simctl delete "$device"
  device=''
}

if [[ "$platform" == swiftui-ios ]]; then
  device=''
  trap 'if [[ -n "$device" ]]; then xcrun simctl shutdown "$device" || true; xcrun simctl delete "$device" || true; fi; rm -rf "$work"' EXIT
  groups="$(python3 - "$plan" "${components[@]}" <<'PYTHON'
import json
import sys

components = json.load(open(sys.argv[1]))["components"]
groups = {}
for component in sys.argv[2:]:
    config = components[component]
    default_device = config.get("swiftuiDevice", "iPhone-17-Pro")
    cases = config.get("platformCases", {}).get("swiftui-ios", [])
    if any("swiftuiDevice" in case for case in cases):
        cases_by_device = {}
        for case in cases:
            device = case.get("swiftuiDevice", default_device)
            filename = f"{component}-{case['variant']}-{case['status']}"
            cases_by_device.setdefault(device, []).append(f"--audit-case={component}:{filename}")
        for device, arguments in cases_by_device.items():
            groups.setdefault(device, []).extend([f"--audit-component={component}", *arguments])
    else:
        groups.setdefault(default_device, []).append(f"--audit-component={component}")
for device, arguments in groups.items():
    print(device, *arguments)
PYTHON
)"
  for pass in "${passes[@]}"; do
    : > "$output/$pass-render.txt"
  done
  while read -r device_type group; do
    read -ra capture_arguments <<< "$group"
    capture_ios_group "$device_type" "${capture_arguments[@]}"
  done <<< "$groups"
fi

for pass in "${passes[@]}"; do
  mkdir -p "$work/$pass"
  case "$platform" in
    cmp-web)
      for component in "${components[@]}"; do
        title="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["components"][sys.argv[2]]["title"])' "$plan" "$component")"
        node scripts/verify_component_browser.mjs --slug "$component" --title "$title" \
          --output "$output/browser/$pass/$component" || capture_status=1
      done
      ;;
    cmp-android)
      python3 shadcn/androidApp/validation/verify_android_catalog.py \
        --registry "$work/registry/registry.json" --device "$android_device" \
        --output "$output/device/$pass" --retry-failed --only "${components[@]}" || capture_status=1
      ;;
    cmp-desktop)
      COMPONENT_PARITY_SCREENSHOT_DIR="$work/$pass" \
        FONTCONFIG_FILE="$work/fonts.conf" \
        XDG_CACHE_HOME="$work/cache" \
        JAVA_TOOL_OPTIONS="${JAVA_TOOL_OPTIONS:-} -Droborazzi.test.record=true" \
        xvfb-run -a -s '-screen 0 1024x768x24' ./gradlew "${desktop_tasks[@]}" --console=plain || capture_status=1
      ;;
    swiftui-ios)
      python3 - "$work/$pass" <<'PYTHON' || capture_status=1
from pathlib import Path
import sys

from PIL import Image

directory = Path(sys.argv[1])
for theme in ("light", "dark"):
    initial = directory / f"popover-default-initial-{theme}.png"
    if not initial.is_file():
        continue
    with Image.open(initial) as image:
        expected_background = image.convert("RGB").getpixel((image.width - 1, image.height - 1))
    for capture in directory.glob(f"popover-*-{theme}.png"):
        with Image.open(capture) as image:
            background = image.convert("RGB").getpixel((image.width - 1, image.height - 1))
        if background != expected_background:
            raise ValueError(f"{capture.name}: drawing the overlay changed the empty viewport background")
PYTHON
      ;;
  esac
  for component in "${components[@]}"; do
    ios_cases=''
    if [[ "$platform" == swiftui-ios ]]; then
      ios_cases="$(python3 -c 'import json, sys; print(*(c["variant"] + ":" + c["status"] for c in json.load(open(sys.argv[1]))["components"][sys.argv[2]].get("platformCases", {}).get("swiftui-ios", [])), sep="\n")' "$plan" "$component")"
    fi
    if [[ -n "$ios_cases" ]]; then
      while IFS= read -r key; do
        for theme in light dark; do
          destination="$output/$pass/$component/${key%%:*}/${key##*:}"
          mkdir -p "$destination"
          cp "$work/$pass/$component-${key/:/-}-$theme.png" "$destination/$theme.png" || capture_status=1
        done
      done <<< "$ios_cases"
      continue
    fi
    destination="$output/$pass/$component/initial"
    mkdir -p "$destination"
    for theme in light dark; do
      case "$platform" in
        cmp-web) source="$output/browser/$pass/$component/desktop-$theme.png" ;;
        cmp-android) source="$output/device/$pass/$theme/$component.png" ;;
        cmp-desktop)
          if [[ "$component" == popover ]]; then
            source="$work/$pass/popover_nova_basic_$theme.png"
          else
            source="$work/$pass/${component}_$theme.png"
          fi
          ;;
        swiftui-ios) source="$work/$pass/$component-$theme.png" ;;
      esac
      if [[ "$platform" == cmp-android ]]; then
        [[ -f "$source" ]] || { capture_status=1; continue; }
        python3 - "$source" "$destination/$theme.png" "$work/android-displays.txt" <<'PY' || capture_status=1
from pathlib import Path
import re
import sys
from PIL import Image

frames = re.findall(
    r"\b(?:mType|type)=statusBars\s+(?:mFrame|frame)=\[0,0\]\[(\d+),(\d+)\]",
    Path(sys.argv[3]).read_text(),
)
with Image.open(sys.argv[1]) as image:
    heights = [int(height) for width, height in frames if int(width) == image.width]
    top = max(heights, default=0)
    if not 0 < top < image.height:
        raise ValueError("Could not find the Android status bar inset for this screenshot")
    image.crop((0, top, image.width, image.height)).save(sys.argv[2])
PY
      elif [[ "$platform" == cmp-desktop ]]; then
        python3 - "$source" "$destination/$theme.png" <<'PY' || capture_status=1
import sys
from PIL import Image

with Image.open(sys.argv[1]) as image:
    bounds = image.convert("RGBA").getchannel("A").getbbox()
    if bounds is None:
        raise ValueError("The desktop screenshot contains no visible pixels")
    image.crop(bounds).save(sys.argv[2])
PY
      else
        cp "$source" "$destination/$theme.png" || capture_status=1
      fi
    done
  done
done
exit "$capture_status"
