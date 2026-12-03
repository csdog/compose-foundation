#!/usr/bin/env bash
set -euo pipefail

build=${1:?Expected a new output directory}
swiftui=shadcn/iosApp
sources="$swiftui/Sources/ComposeFoundationSwiftUI"
sheet="$sources/FoundationSheet.swift"
header="$sources/FoundationPresentationHeader.swift"
app="$build/SheetRTLFocusAudit.app"
mkdir -p "$app/Contents/MacOS" "$build/source/$sources"

check_blob() {
  test "$(git hash-object "$1")" = "$2"
}
check_blob "$sheet" fb9696d15d6f5ca2bd3ac2614be809488f929172
check_blob "$header" 723e55f28b7cd2b74d298d8c5345f6cabc1299a6
cp "$sheet" "$header" "$build/source/$sources/"
sed 's/^$/ /' <<'WINDOW_SCOPE_PATCH' | patch -s -p1 -d "$build/source"
diff --git a/shadcn/iosApp/Sources/ComposeFoundationSwiftUI/FoundationPresentationHeader.swift b/shadcn/iosApp/Sources/ComposeFoundationSwiftUI/FoundationPresentationHeader.swift
index 723e55f2..cbd075f6 100644
--- a/shadcn/iosApp/Sources/ComposeFoundationSwiftUI/FoundationPresentationHeader.swift
+++ b/shadcn/iosApp/Sources/ComposeFoundationSwiftUI/FoundationPresentationHeader.swift
@@ -6,14 +6,21 @@ import AppKit
 @MainActor
 func foundationEndEditingBeforeBackdropDismissal() {
     #if os(macOS)
+    foundationEndEditingBeforeBackdropDismissal(in: NSApplication.shared.keyWindow)
+    #endif
+}
+
+#if os(macOS)
+@MainActor
+func foundationEndEditingBeforeBackdropDismissal(in window: NSWindow?) {
     // Return keyboard routing to the content view when ending native field editing.
     // Making the window first responder can leave the dismissal callback unable to set SwiftUI focus.
-    if let window = NSApplication.shared.keyWindow,
+    if let window, window.isKeyWindow,
        let editor = window.firstResponder as? NSTextView, editor.isFieldEditor {
         window.makeFirstResponder(window.contentView)
     }
-    #endif
 }
+#endif

 struct FoundationPresentationHeader<Close: View>: View {
     @Environment(\.foundationTheme) private var theme
diff --git a/shadcn/iosApp/Sources/ComposeFoundationSwiftUI/FoundationSheet.swift b/shadcn/iosApp/Sources/ComposeFoundationSwiftUI/FoundationSheet.swift
index fb9696d1..1b2a863d 100644
--- a/shadcn/iosApp/Sources/ComposeFoundationSwiftUI/FoundationSheet.swift
+++ b/shadcn/iosApp/Sources/ComposeFoundationSwiftUI/FoundationSheet.swift
@@ -1,4 +1,7 @@
 import SwiftUI
+#if os(macOS)
+import AppKit
+#endif

 public struct FoundationSheet<SheetContent: View>: ViewModifier {
     @Environment(\.foundationTheme) private var theme
@@ -259,16 +262,19 @@ public struct FoundationSheet<SheetContent: View>: ViewModifier {
         guard pendingBackdropClose == nil else { return }
         let request = UUID()
         pendingBackdropClose = request
-        // Let the AppKit mouse event finish routing focus before removing the editing field.
-        DispatchQueue.main.async {
+        let clickWindow = NSApplication.shared.currentEvent.flatMap { event -> NSWindow? in
+            guard event.type == .leftMouseDown || event.type == .leftMouseUp else { return nil }
+            return event.window
+        }
+        // Let AppKit finish routing the click. Only the originating window may end editing.
+        DispatchQueue.main.async { [weak clickWindow] in
             guard pendingBackdropClose == request else { return }
             pendingBackdropClose = nil
             guard isPresented else { return }
-            foundationEndEditingBeforeBackdropDismissal()
+            foundationEndEditingBeforeBackdropDismissal(in: clickWindow)
             close()
         }
         #else
-        foundationEndEditingBeforeBackdropDismissal()
         close()
         #endif
     }
WINDOW_SCOPE_PATCH
check_blob "$build/source/$sheet" 1b2a863dcb59d9dfedb336de04e6473d91d4d6b2
check_blob "$build/source/$header" cbd075f601422172e81e14ef474a15c3cfcf1445

# Compile exact baseline files. Isolate only the validated overload used by the alternate Sheet.
python3 - "$build" "$sheet" "$header" <<'SWIFT_VARIANT'
from pathlib import Path
import sys
build, sheet, header = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
source = (build / "source" / sheet).read_text()
name = "public struct FoundationSheet<"
assert source.count(name) == 1
(build / "WindowScopedSheet.swift").write_text(source.replace(name, "public struct WindowScopedSheet<", 1))
helper = (build / "source" / header).read_text()
signature = "@MainActor\nfunc foundationEndEditingBeforeBackdropDismissal(in window: NSWindow?)"
start = helper.index(signature)
end = helper.index("\n#endif", start)
(build / "WindowScopedSheetHelper.swift").write_text("import AppKit\n\n" + helper[start:end] + "\n")
SWIFT_VARIANT

plist="$app/Contents/Info.plist"
plutil -create xml1 "$plist"
plutil -insert CFBundleExecutable -string SheetRTLFocusAudit "$plist"
plutil -insert CFBundleIdentifier -string com.composefoundation.sheet-rtl-focus-ab "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"
xcrun swiftc -swift-version 6 -parse-as-library -D SHEET_RTL_WINDOW_AB \
  -target "$(uname -m)-apple-macos14.0" \
  "$sources"/Foundation{Theme,ButtonStyle,Input,PresentationHeader,Drawer,Dialog,Sheet}.swift \
  "$build"/WindowScopedSheet{,Helper}.swift "$swiftui/validation/MacPresentationFocusAudit.swift" \
  -o "$app/Contents/MacOS/SheetRTLFocusAudit"

failed=0
for round in 1 2 3; do
  kinds=(sheet-rtl sheet-rtl-scoped)
  if [[ "$round" == 2 ]]; then kinds=(sheet-rtl-scoped sheet-rtl); fi
  for kind in "${kinds[@]}"; do
    log="$build/$kind-$round.log"
    : > "$log"
    open -n -W --stdout "$log" --stderr "$log" "$app" --args "$kind" --trace-sheet-rtl || failed=1
    cat "$log"
    if ! grep -q '^RTL backdrop mouse=down key=true' "$log" ||
       ! grep -q '^RTL backdrop mouse=up key=true' "$log" ||
       ! grep -q '^RTL dismissals=3 ' "$log"; then
      echo "::error::$kind trial $round lacked real window input or the dismissal callback"
      failed=1
    elif [[ $(grep -c '^PASS:' "$log" || true) == 3 ]] &&
       grep -Fxq "PASS: $kind accepts form input, dismisses by backdrop, reopens by keyboard, and closes again" "$log" &&
       ! grep -q '^FAIL ' "$log"; then
      echo "$kind trial $round: focus and keyboard reopening passed"
    elif [[ "$kind" == sheet-rtl ]] && [[ $(grep -c '^PASS:' "$log" || true) == 2 ]] &&
       grep -q '^FAIL The backdrop did not dismiss and restore the trigger: presented=false, triggerFocused=false, dismissals=3,' "$log"; then
      echo "$kind trial $round: reproduced the frozen control focus failure"
    else
      echo "::error::$kind trial $round failed its original focus and keyboard contract"
      failed=1
    fi
  done
done
exit "$failed"
