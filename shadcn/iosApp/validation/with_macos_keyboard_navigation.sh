#!/usr/bin/env bash
set -euo pipefail

if [[ "${GITHUB_ACTIONS:-}" != true || "$#" == 0 ]]; then
    echo 'Run a command with Keyboard navigation on in a GitHub-hosted macOS job.' >&2
    exit 2
fi

domain=NSGlobalDomain
key=AppleKeyboardUIMode
if previous=$(defaults read "$domain" "$key" 2>&1); then
    if [[ "$(defaults read-type "$domain" "$key")" != 'Type is integer' || ! "$previous" =~ ^[0-3]$ ]]; then
        echo 'INCONCLUSIVE: Unexpected macOS Keyboard navigation preference.' >&2
        exit 2
    fi
elif [[ "$previous" == *'does not exist'* ]]; then
    previous=''
else
    echo 'INCONCLUSIVE: Could not read the macOS Keyboard navigation preference.' >&2
    exit 2
fi

requested=$((${previous:-0} | 2))
if [[ "$requested" == "$previous" ]]; then
    exec "$@"
fi

restore_keyboard_navigation() {
    local result=$?
    trap - EXIT
    if [[ -n "$previous" ]]; then
        if ! defaults write "$domain" "$key" -int "$previous" ||
           [[ "$(defaults read "$domain" "$key")" != "$previous" ]]; then
            echo 'FAIL: Could not restore the macOS Keyboard navigation preference.' >&2
            result=1
        fi
    else
        defaults delete "$domain" "$key" >/dev/null 2>&1 || true
        local restored
        if restored=$(defaults read "$domain" "$key" 2>&1) || [[ "$restored" != *'does not exist'* ]]; then
            echo 'FAIL: Could not remove the temporary macOS Keyboard navigation preference.' >&2
            result=1
        fi
    fi
    exit "$result"
}
trap restore_keyboard_navigation EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if ! defaults write "$domain" "$key" -int "$requested" ||
   [[ "$(defaults read "$domain" "$key")" != "$requested" ]]; then
    echo 'INCONCLUSIVE: Could not enable macOS Keyboard navigation.' >&2
    exit 2
fi
"$@"
