#!/usr/bin/env bash
set -euo pipefail

output=${1:-${RUNNER_TEMP:?Provide an output directory or RUNNER_TEMP}/drawer-product-exit}
mkdir -p "$output"
output=$(cd "$output" && pwd)
validation=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
swiftui=$(dirname "$validation")
repo=$(git -C "$swiftui" rev-parse --show-toplevel)
git -C "$repo" rev-parse HEAD > "$output/revision.txt"
git -C "$repo" hash-object "$swiftui/Sources/ComposeFoundationSwiftUI/FoundationDrawer.swift" > "$output/drawer-source-blob.txt"
scratch=$(mktemp -d)
app="$scratch/DrawerProductAudit.app"
mkdir -p "$app/Contents/MacOS"
preference=com.apple.universalaccess
saved=absent
if previous=$(defaults read "$preference" reduceMotion 2>/dev/null); then
  test "$(defaults read-type "$preference" reduceMotion)" = 'Type is boolean'
  case "$previous" in
    0|false|NO) saved=false ;;
    1|true|YES) saved=true ;;
    *) exit 2 ;;
  esac
fi
cleanup() {
  if [[ "$saved" == absent ]]; then
    defaults delete "$preference" reduceMotion 2>/dev/null || true
  else
    defaults write "$preference" reduceMotion -bool "$saved"
  fi
  rm -rf "$scratch"
}
trap cleanup EXIT

plist="$app/Contents/Info.plist"
plutil -create xml1 "$plist"
plutil -insert CFBundleExecutable -string DrawerProductAudit "$plist"
plutil -insert CFBundleIdentifier -string com.composefoundation.drawer-product-audit "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"
sources="$swiftui/Sources/ComposeFoundationSwiftUI"
python3 "$validation/verify_drawer_exit_key_model.py" "$sources/FoundationDrawer.swift" 2>&1 | tee "$output/key-model.log"
xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
  "$sources"/Foundation{Theme,ButtonStyle,PresentationHeader,Drawer}.swift \
  "$validation/MacNovaDrawerProductAudit.swift" -o "$app/Contents/MacOS/DrawerProductAudit" \
  2>&1 | tee "$output/build.log"
defaults write "$preference" reduceMotion -bool false

printf 'scenario\tstatus\n' > "$output/results.tsv"
result=0
for scenario in normal reversal external window-controls held-keys; do
  log="$output/$scenario.log"
  case_result=0
  open -n -W --stdout "$log" --stderr "$log" "$app" --args "$scenario" || case_result=1
  cat "$log" || case_result=1
  grep -Fxq 'DRAWER_PRODUCT_VETO panelP=true backgroundB=false returnRequests=1' "$log" || case_result=1
  if [[ "$scenario" == window-controls ]]; then
    grep -Fxq 'DRAWER_PRODUCT_WINDOW_CONTROL ownerP=false modifiedP=true foreignP=true' "$log" || case_result=1
  else
    grep -Fxq 'DRAWER_PRODUCT_SAMPLE phase=first eligible=true backgroundEnabled=true B=0 P=0 returnWrites=0 D=0' "$log" || case_result=1
    if [[ "$scenario" == held-keys ]]; then
      grep -Fxq 'DRAWER_PRODUCT_HELD_REOPEN ingress=true repeat=false release=false fresh=true callbacks=0' "$log" || case_result=1
      grep -Fxq 'DRAWER_PRODUCT_HELD_CLOSE ingress=true repeat=false release=false fresh=true focus=true callbacks=1' "$log" || case_result=1
    else
      grep -Fxq 'DRAWER_PRODUCT_RESULT focus=true reopenedByD=true backgroundB=true callbacks=1 immediateSafe=true exitSafe=true' "$log" || case_result=1
    fi
  fi
  if [[ "$scenario" == reversal ]]; then
    grep -Fxq 'DRAWER_PRODUCT_RELEASES beforeRender=false afterRender=false fresh=true' "$log" || case_result=1
    grep -Fxq 'DRAWER_PRODUCT_REVERSED panelP=true backgroundB=false callbacks=0' "$log" || case_result=1
    grep -Fxq 'DRAWER_PRODUCT_SAMPLE phase=final eligible=true backgroundEnabled=true B=0 P=0 returnWrites=0 D=0' "$log" || case_result=1
  fi
  if [[ "$scenario" == external ]]; then
    grep -Fxq 'DRAWER_PRODUCT_IMMEDIATE B=0 P=0 returnWrites=0 D=0' "$log" || case_result=1
  fi
  if grep -q '^FAIL:' "$log" || ! grep -Fxq "PASS: Nova Drawer product $scenario" "$log"; then case_result=1; fi
  printf '%s\t%s\n' "$scenario" "$case_result" | tee -a "$output/results.tsv"
  if [[ "$case_result" != 0 ]]; then result=1; fi
done
exit "$result"
