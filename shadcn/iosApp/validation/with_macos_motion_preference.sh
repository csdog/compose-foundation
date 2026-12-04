#!/usr/bin/env bash
set -euo pipefail

desired=${1:?Pass true or false for Reduce Motion, followed by the audit command}
shift
case "$desired" in true|false) ;; *) exit 2 ;; esac
if (( $# == 0 )); then exit 2; fi

domain=com.apple.universalaccess
key=reduceMotion
saved=absent
if previous=$(defaults read "$domain" "$key" 2>/dev/null); then
  test "$(defaults read-type "$domain" "$key")" = 'Type is boolean'
  case "$previous" in
    0|false|NO) saved=false ;;
    1|true|YES) saved=true ;;
    *) exit 2 ;;
  esac
fi

restore() {
  if [[ "$saved" == absent ]]; then
    defaults delete "$domain" "$key" 2>/dev/null || true
  else
    defaults write "$domain" "$key" -bool "$saved"
  fi
}
trap restore EXIT

defaults write "$domain" "$key" -bool "$desired"
"$@"
