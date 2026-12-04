#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass a directory for the Dialog window-origin audit logs}
mkdir -p "$output"
output=$(cd "$output" && pwd)
validation=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(git -C "$validation" rev-parse --show-toplevel)
revision=$(git -C "$repo" rev-parse --verify "${2:-HEAD}^{commit}")
source_path=shadcn/iosApp/Sources/ComposeFoundationSwiftUI
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
sources="$scratch/sources"
mkdir -p "$sources" "$scratch/global"
printf 'source %s\ncounterfactual replaces only the originating mouse window capture with NSApplication.shared.keyWindow\n' \
  "$revision" > "$output/revision.txt"

for source in Foundation{Theme,ButtonStyle,PresentationHeader,Drawer,Dialog,Sheet}.swift; do
  git -C "$repo" show "$revision:$source_path/$source" > "$sources/$source"
done
python3 - "$sources/FoundationDialog.swift" "$scratch/global/FoundationDialog.swift" <<'PY'
from pathlib import Path
import sys

current = """        let clickWindow = NSApplication.shared.currentEvent.flatMap { event -> NSWindow? in
            guard event.type == .leftMouseDown || event.type == .leftMouseUp else { return nil }
            return event.window
        }"""
legacy = "        let clickWindow = NSApplication.shared.keyWindow"
source = Path(sys.argv[1]).read_text()
if source.count(current) != 1:
    raise SystemExit("The frozen Dialog source does not have exactly one expected capture to replace")
Path(sys.argv[2]).write_text(source.replace(current, legacy))
PY

audit() {
  local mode=$1 dialog=$2 expected=$3
  shift 3
  local app="$scratch/DialogWindowOrigin-$mode.app"
  local plist="$app/Contents/Info.plist"
  local compile_log="$output/$mode-compile.log"
  local log="$output/$mode.log"
  mkdir -p "$app/Contents/MacOS" || return 1
  : > "$log"
  if ! xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
    "$sources"/Foundation{Theme,ButtonStyle,PresentationHeader,Drawer,Sheet}.swift "$dialog" \
    "$validation/MacDialogWindowOriginAudit.swift" -o "$app/Contents/MacOS/DialogWindowOriginAudit" \
    > "$compile_log" 2>&1; then
    cat "$compile_log"
    return 1
  fi
  plutil -create xml1 "$plist" &&
    plutil -insert CFBundleExecutable -string DialogWindowOriginAudit "$plist" &&
    plutil -insert CFBundleIdentifier -string "com.composefoundation.dialog-window-origin.$mode" "$plist" &&
    plutil -insert CFBundlePackageType -string APPL "$plist" || return 1

  local status=0
  open -n -W --stdout "$log" --stderr "$log" "$app" "$@" || status=$?
  cat "$log"
  if grep -q '^INCONCLUSIVE:' "$log"; then return 2; fi
  [[ "$status" == 0 ]] && ! grep -q '^FAIL:' "$log" && grep -Fxq "$expected" "$log"
}

candidate=0
audit candidate "$sources/FoundationDialog.swift" \
  'PASS: event-window capture preserves the same unrelated editor and its next native key' || candidate=$?
global=0
audit global "$scratch/global/FoundationDialog.swift" \
  'PASS: key-window capture terminates the unrelated native editor' --args --expect-global-capture || global=$?
printf 'candidate\t%d\nglobal\t%d\n' "$candidate" "$global" > "$output/results.tsv"
if (( candidate == 1 || global == 1 )); then exit 1; fi
if (( candidate == 2 || global == 2 )); then exit 2; fi
