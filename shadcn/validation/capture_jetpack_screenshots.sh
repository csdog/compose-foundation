#!/usr/bin/env bash
set -euo pipefail

output="$1"
update="$2"
shift 2
passes=(actual)
if [[ "$update" == true ]]; then
  passes+=(repeat)
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
device="${ANDROID_SERIAL:?Set ANDROID_SERIAL to the running Android emulator}"
package=com.toutiaoyan.compose.ui.animation
test_class=com.toutiaoyan.compose.ui.validation.ComponentScreenshotTest
python3 shadcn/validation/prepare_jetpack_sheet.py "$work" "$@"
./gradlew -p "$work" -PcomponentScreenshotFixture assembleDebug assembleDebugAndroidTest --max-workers=2 --stacktrace
adb -s "$device" install -r "$work/build/outputs/apk/debug/jetpack-sheet-animation-debug.apk"
adb -s "$device" install -r -t "$work/build/outputs/apk/androidTest/debug/jetpack-sheet-animation-debug-androidTest.apk"
adb -s "$device" shell input keyevent KEYCODE_WAKEUP
adb -s "$device" shell wm dismiss-keyguard

for pass in "${passes[@]}"; do
  for component in "$@"; do
    destination="$output/$pass/$component/initial"
    mkdir -p "$destination"
    for theme in light dark; do
      result="$(adb -s "$device" shell am instrument -w -e class "$test_class" \
        -e component "$component" -e theme "$theme" "$package.test/androidx.test.runner.AndroidJUnitRunner")"
      printf '%s\n' "$result"
      grep -Fq 'OK (1 test)' <<<"$result"
      adb -s "$device" pull "/sdcard/Android/data/$package/files/component.png" "$destination/$theme.png"
    done
  done
done
