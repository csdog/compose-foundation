#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
platform="${1:?Pass cmp-android or jetpack-compose}"
output="${2:?Pass the output root}/$platform/sheet-open/actual"
test_class=com.toutiaoyan.compose.ui.components.sheet.SheetAndroidAnimationTest
mode="${3:-build-and-capture}"
case "$mode" in
  build-and-capture|--build-only|--skip-build) ;;
  *) echo "Unsupported build mode $mode" >&2; exit 2 ;;
esac
app_apk=
case "$platform" in
  cmp-android)
    build_args=(:shadcn:core:packageAndroidDeviceTest)
    test_package=com.toutiaoyan.compose.ui.test
    package="$test_package"
    test_apk=shadcn/shared/build/outputs/apk/androidTest/core-androidTest.apk
    ;;
  jetpack-compose)
    project="$PWD/build/shadcn-audit/jetpack-sheet"
    build_args=(-p "$project" assembleDebug assembleDebugAndroidTest)
    package=com.toutiaoyan.compose.ui.animation
    test_package="$package.test"
    app_apk="$project/build/outputs/apk/debug/jetpack-sheet-animation-debug.apk"
    test_apk="$project/build/outputs/apk/androidTest/debug/jetpack-sheet-animation-debug-androidTest.apk"
    ;;
  *) echo "Unsupported Android platform $platform" >&2; exit 2 ;;
esac
if [[ "$mode" != --skip-build ]]; then
  if [[ "$platform" == jetpack-compose ]]; then
    python3 shadcn/validation/prepare_jetpack_sheet.py "$project"
  fi
  ./gradlew "${build_args[@]}" --max-workers=2 --stacktrace
fi
if [[ "$mode" == --build-only ]]; then exit 0; fi
adb shell settings put system screen_off_timeout 2147483647
adb shell svc power stayon true
adb shell settings put global window_animation_scale 0
adb shell settings put global transition_animation_scale 0
adb shell settings put global animator_duration_scale 1
adb shell settings put global sysui_demo_allowed 1
adb shell am broadcast -a com.android.systemui.demo -e command enter
adb shell am broadcast -a com.android.systemui.demo -e command clock -e hhmm 0941
adb shell am broadcast -a com.android.systemui.demo -e command battery -e level 100 -e plugged false
adb shell am broadcast -a com.android.systemui.demo -e command notifications -e visible false
if [[ -n "$app_apk" ]]; then adb install -r "$app_apk"; fi
adb install -r -t "$test_apk"
adb shell pm clear "$package"
adb shell input keyevent KEYCODE_WAKEUP
adb shell wm dismiss-keyguard
adb shell cmd statusbar collapse
instrument() {
  adb shell am instrument -w -e class "$test_class" "$test_package/androidx.test.runner.AndroidJUnitRunner"
}

status=0
result="$(instrument)" || status=$?
printf '%s\n' "$result"
if [[ "$status" != 0 ]] || ! grep -Fq 'OK (1 test)' <<<"$result"; then
  focus="$(adb shell dumpsys window | grep -E 'mCurrentFocus|mFocusedApp' || true)"
  printf '%s\n' "$focus"
  if [[ "${SHEET_RETRY_EMULATOR_LAUNCHER_ANR:-}" != 1 ]] ||
    ! grep -Eq '^emulator-[0-9]+$' <<<"$(adb get-serialno)" ||
    ! grep -Fq "the Sheet fixture owns the active window for $package" <<<"$result" ||
    ! grep -Eq 'mCurrentFocus=.*Application Not Responding: com\.google\.android\.apps\.nexuslauncher' <<<"$focus"; then
    exit 1
  fi
  echo 'Retrying capture after the hosted emulator launcher blocked the fixture window'
  adb shell am force-stop com.google.android.apps.nexuslauncher
  adb shell wm dismiss-keyguard
  adb shell pm clear "$package"
  status=0
  result="$(instrument)" || status=$?
  printf '%s\n' "$result"
  if [[ "$status" != 0 ]] || ! grep -Fq 'OK (1 test)' <<<"$result"; then
    adb shell dumpsys window | grep -E 'mCurrentFocus|mFocusedApp' || true
    exit 1
  fi
fi
mkdir -p "$output"
adb pull "/sdcard/Android/data/$package/files/sheet-animation/." "$output"
