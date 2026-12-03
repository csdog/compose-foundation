#!/usr/bin/env bash
# Opt-in diagnostic. The checkout must contain the frozen control commit.
set -euo pipefail

build=${1:?Usage: probe_sheet_backdrop_window_macos.sh /path/to/new-output-directory}
root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
swiftui="$root/shadcn/iosApp"
sources="$swiftui/Sources/ComposeFoundationSwiftUI"
control=c96510ef3a553a89f98696e9776a822b9dc542b4
control_path=shadcn/iosApp/Sources/ComposeFoundationSwiftUI/FoundationSheet.swift
control_blob=d14c309b89033222653f998e6e258fab8cfb9c62

if [[ $(git -C "$root" rev-parse "$control:$control_path") != "$control_blob" ]]; then
  echo "Missing or unexpected frozen control Sheet. Use a checkout containing $control."
  exit 1
fi

app="$build/SheetBackdropWindowAudit.app"
mkdir -p "$app/Contents/MacOS"
plist="$app/Contents/Info.plist"
plutil -create xml1 "$plist"
plutil -insert CFBundleExecutable -string SheetBackdropWindowAudit "$plist"
plutil -insert CFBundleIdentifier -string com.composefoundation.sheet-backdrop-window-audit "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"

# Rename the frozen Sheet modifier and its private heading helper in the generated diagnostic only.
git -C "$root" cat-file blob "$control_blob" | python3 -c '
import sys
source = sys.stdin.read()
end = "/// A button that toggles the same presentation binding used by a `Sheet`."
start = "public struct Sheet<"
assert source.count(end) == 1 and source.count(start) == 1
modifier = source.split(end, 1)[0].replace(start, "public struct BackdropControlSheet<", 1)
sys.stdout.write(modifier.replace("SheetHeadingFocus", "BackdropControlSheetHeadingFocus"))
' > "$build/BackdropControlSheet.swift"

xcrun swiftc -swift-version 6 -parse-as-library -D SHEET_BACKDROP_WINDOW_AB \
  -target "$(uname -m)-apple-macos14.0" \
  "$sources"/Foundation{Theme,ButtonStyle,Input,PresentationHeader,Drawer,Dialog,Sheet}.swift \
  "$build/BackdropControlSheet.swift" "$swiftui/validation/MacPresentationFocusAudit.swift" \
  -o "$app/Contents/MacOS/SheetBackdropWindowAudit"

run() {
  local log="$build/$1.log"
  shift
  : > "$log"
  if ! open -n -W --stdout "$log" --stderr "$log" "$app" --args "$@"; then
    cat "$log"
    echo "LaunchServices failed for $log"
    return 1
  fi
  cat "$log"
}

failed=0
run control sheet-rtl-backdrop-control --check-sheet-backdrop-window || failed=1
run candidate sheet-rtl --check-sheet-backdrop-window || failed=1
run single-window-control sheet-rtl-backdrop-control || failed=1
run single-window sheet-rtl || failed=1

if ! grep -q '^TWO_WINDOW mouseUpA=true switchedBeforeClose=true keyBAtClose=true editingBAtClose=false$' "$build/control.log" ||
   ! grep -q "^FAIL Window A backdrop dismissal ended Window B's native field editing:" "$build/control.log"; then
  echo "Frozen control did not reproduce the expected field editor loss with a verified window handoff."
  failed=1
fi
if ! grep -q '^TWO_WINDOW mouseUpA=true switchedBeforeClose=true keyBAtClose=true editingBAtClose=true$' "$build/candidate.log" ||
   ! grep -q "^PASS: Sheet backdrop closes Window A without ending Window B's field editing$" "$build/candidate.log"; then
  echo "Candidate did not verify Window B's continued editing after the verified window handoff."
  failed=1
fi
for mode in single-window-control single-window; do
  kind=sheet-rtl
  if [[ "$mode" == single-window-control ]]; then kind=sheet-rtl-backdrop-control; fi
  log="$build/$mode.log"
  if ! grep -q '^RTL_REOPEN_READY focus=' "$log" ||
     ! grep -q "^PASS: $kind accepts form input, dismisses by backdrop and reopens by keyboard$" "$log" ||
     [[ $(grep -c '^PASS:' "$log") != 3 ]]; then
    echo "$mode did not verify the existing single-window RTL assertions."
    failed=1
  fi
done
exit "$failed"
