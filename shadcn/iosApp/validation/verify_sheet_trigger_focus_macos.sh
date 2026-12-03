#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass a directory for native SheetTrigger logs}
mode=${2:-current-settings}
case "$mode" in
    current-settings) ;;
    hosted-keyboard-navigation)
        if [[ "${GITHUB_ACTIONS:-}" != true ]]; then
            echo 'Use current-settings on a local Mac and enable Keyboard navigation in System Settings.' >&2
            exit 2
        fi
        ;;
    *) echo "Unknown SheetTrigger audit mode: $mode" >&2; exit 2 ;;
esac
mkdir -p "$output"
scratch=$(mktemp -d)
keyboard_domain=NSGlobalDomain
keyboard_key=AppleKeyboardUIMode
keyboard_changed=false
previous_keyboard_type=absent
previous_keyboard_mode=''
keyboard_log="$output/keyboard-navigation.log"
motion_domain=com.apple.universalaccess
motion_key=reduceMotion
previous_motion=''
motion_changed=false

cleanup() {
    local status=$?
    trap - EXIT
    if [[ "$keyboard_changed" == true ]]; then
        if [[ "$previous_keyboard_type" == absent ]]; then
            if defaults read "$keyboard_domain" "$keyboard_key" >/dev/null 2>&1; then
                defaults delete "$keyboard_domain" "$keyboard_key" || status=1
            fi
            if defaults read "$keyboard_domain" "$keyboard_key" >/dev/null 2>"$scratch/keyboard-read-error" ||
                ! grep -Fq 'does not exist' "$scratch/keyboard-read-error"; then
                echo 'FAIL: Could not restore the absent Keyboard navigation preference.' | tee -a "$keyboard_log"
                status=1
            else
                echo 'Restored Keyboard navigation preference to absent.' | tee -a "$keyboard_log"
            fi
        elif defaults write "$keyboard_domain" "$keyboard_key" -int "$previous_keyboard_mode" &&
            [[ "$(defaults read "$keyboard_domain" "$keyboard_key")" == "$previous_keyboard_mode" &&
               "$(defaults read-type "$keyboard_domain" "$keyboard_key")" == "$previous_keyboard_type" ]]; then
            printf 'Restored Keyboard navigation preference: %s, value=%s\n' "$previous_keyboard_type" "$previous_keyboard_mode" |
                tee -a "$keyboard_log"
        else
            echo 'FAIL: Could not restore the original Keyboard navigation preference.' | tee -a "$keyboard_log"
            status=1
        fi
    fi
    if [[ "$motion_changed" == true ]]; then
        case "$previous_motion" in
            1|true|YES) defaults write "$motion_domain" "$motion_key" -bool true || status=1 ;;
            0|false|NO) defaults write "$motion_domain" "$motion_key" -bool false || status=1 ;;
            '') defaults delete "$motion_domain" "$motion_key" || status=1 ;;
        esac
    fi
    rm -rf "$scratch"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
app="$scratch/SheetTriggerFocusAudit.app"
mkdir -p "$app/Contents/MacOS"
plist="$app/Contents/Info.plist"
plutil -create xml1 "$plist"
plutil -insert CFBundleExecutable -string SheetTriggerFocusAudit "$plist"
plutil -insert CFBundleIdentifier -string com.composefoundation.sheet-trigger-focus-audit "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"

swiftui=shadcn/iosApp
sources="$swiftui/Sources/ComposeFoundationSwiftUI"
trace_flags=()
if [[ "${SHEET_TRIGGER_FOCUS_TRACE:-0}" == 1 ]]; then trace_flags=(-D SHEET_TRIGGER_FOCUS_TRACE); fi
xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
    ${trace_flags[@]+"${trace_flags[@]}"} \
    "$sources"/Foundation{Theme,ButtonStyle,PresentationHeader,Input,Sheet}.swift \
    "$swiftui/validation/MacSheetTriggerFocusAudit.swift" \
    -o "$app/Contents/MacOS/SheetTriggerFocusAudit"

if [[ "$mode" == hosted-keyboard-navigation ]]; then
    if previous_keyboard_mode=$(defaults read "$keyboard_domain" "$keyboard_key" 2>"$scratch/keyboard-read-error"); then
        previous_keyboard_type=$(defaults read-type "$keyboard_domain" "$keyboard_key" 2>/dev/null) || previous_keyboard_type=unknown
        if [[ "$previous_keyboard_type" != 'Type is integer' || ! "$previous_keyboard_mode" =~ ^[0-3]$ ]]; then
            echo 'INCONCLUSIVE: Keyboard navigation preference has an unexpected type or bitmask.' | tee "$keyboard_log"
            exit 2
        fi
    elif ! grep -Fq 'does not exist' "$scratch/keyboard-read-error"; then
        echo 'INCONCLUSIVE: Could not read the existing Keyboard navigation preference.' | tee "$keyboard_log"
        exit 2
    fi
    printf 'Saved Keyboard navigation preference: %s, value=%s\n' "$previous_keyboard_type" "${previous_keyboard_mode:-unset}" |
        tee "$keyboard_log"
    # The all-controls Tab bit belongs to Keyboard navigation, not Accessibility Full Keyboard Access.
    requested_keyboard_mode=$((${previous_keyboard_mode:-0} | 2))
    if [[ "$previous_keyboard_mode" != "$requested_keyboard_mode" ]]; then
        keyboard_changed=true
        if ! defaults write "$keyboard_domain" "$keyboard_key" -int "$requested_keyboard_mode" ||
            [[ "$(defaults read "$keyboard_domain" "$keyboard_key")" != "$requested_keyboard_mode" ]]; then
            echo 'INCONCLUSIVE: Could not set the hosted user Keyboard navigation preference.' | tee -a "$keyboard_log"
            exit 2
        fi
    fi
    printf 'Requested Keyboard navigation value=%s; each app checks the AppKit getter.\n' "$requested_keyboard_mode" |
        tee -a "$keyboard_log"
fi

audit_args=()
case "${3:-all}" in
    originating) scenarios=(first second caller-override nested-host) ;;
    nested-focus)
        if [[ "${SHEET_TRIGGER_FOCUS_TRACE:-0}" != 1 ]]; then
            echo 'Use SHEET_TRIGGER_FOCUS_${SHEET_TRIGGER_FOCUS_TRACE:-0}=1 with the nested-focus scenario.' >&2
            exit 2
        fi
        scenarios=(nested-host)
        audit_args+=(--require-edge-close-focus)
        ;;
    reduced-return)
        [[ "${SHEET_TRIGGER_FOCUS_TRACE:-0}" == 1 ]] || exit 2
        scenarios=(reduced-return)
        audit_args+=(--require-edge-close-focus)
        ;;
    rtl-edited)
        [[ "${SHEET_TRIGGER_FOCUS_TRACE:-0}" == 1 && "${GITHUB_ACTIONS:-}" == true ]] || exit 2
        if previous_motion=$(defaults read "$motion_domain" "$motion_key" 2>"$scratch/motion-read-error"); then
            case "$previous_motion" in
                0|1|true|false|YES|NO) ;;
                *) echo 'Could not interpret the existing Reduce Motion preference.' >&2; exit 2 ;;
            esac
        elif ! grep -Fq 'does not exist' "$scratch/motion-read-error"; then
            echo 'Could not read the existing Reduce Motion preference.' >&2
            exit 2
        fi
        scenarios=(rtl-edited-normal rtl-edited-reduced)
        audit_args+=(--require-edge-close-focus)
        ;;
    programmatic) scenarios=(programmatic) ;;
    all) scenarios=(first second caller-override nested-host programmatic) ;;
    *) echo 'Use originating, nested-focus, reduced-return, rtl-edited, programmatic, or all as the scenario group.' >&2; exit 2 ;;
esac

status=0
for scenario in "${scenarios[@]}"; do
    case "$scenario" in
        rtl-edited-normal)
            defaults write "$motion_domain" "$motion_key" -bool false
            motion_changed=true
            ;;
        rtl-edited-reduced)
            defaults write "$motion_domain" "$motion_key" -bool true
            motion_changed=true
            ;;
    esac
    log="$output/$scenario.log"
    : > "$log"
    launch_status=0
    open -n -W --stdout "$log" --stderr "$log" "$app" --args "$scenario" ${audit_args[@]+"${audit_args[@]}"} || launch_status=$?
    cat "$log"
    if grep -q '^FAIL:' "$log"; then
        status=1
    elif grep -q '^INCONCLUSIVE:' "$log"; then
        if [[ "$status" == 0 ]]; then status=2; fi
    elif [[ "$launch_status" != 0 ]] || ! grep -q '^PASS:' "$log" || ! grep -Fxq "COMPLETE: $scenario" "$log"; then
        status=1
    fi
done
exit "$status"
