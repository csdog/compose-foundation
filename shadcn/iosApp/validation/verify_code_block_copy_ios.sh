#!/usr/bin/env bash
set -euo pipefail

device=${1:?Usage: verify_code_block_copy_ios.sh SIMULATOR_UDID OUTPUT_DIRECTORY}
output=${2:?Provide an output directory}
case "${3:-code-block-copy}" in
  code-block-copy) scheme=CodeBlockCopyAudit; test_target=CodeBlockCopyUITests ;;
  resizable) scheme=ResizableAudit; test_target=ResizableUITests ;;
  *) echo "Unknown UI audit suite: $3" >&2; exit 2 ;;
esac
suite=${3:-code-block-copy}
validation=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
swiftui=$(dirname "$validation")
mkdir -p "$output"
output=$(cd "$output" && pwd)
run=$(mktemp -d "$output/$suite.XXXXXX")
cd "$run"
xcodebuild -version > environment.txt
cat > project.yml <<YAML
name: $scheme
options:
  deploymentTarget:
    iOS: "14.0"
settings:
  base:
    SWIFT_VERSION: "6.0"
targets:
  ComposeFoundationAudit:
    type: application
    platform: iOS
    sources:
      - "$swiftui/Sources/ComposeFoundationSwiftUI"
      - "$validation/AuditFixtures.swift"
      - "$validation/IOSAuditApp.swift"
    settings:
      base:
        INFOPLIST_FILE: "$validation/IOSAuditInfo.plist"
        PRODUCT_BUNDLE_IDENTIFIER: com.toutiaoyan.compose.foundation.audit
        OTHER_SWIFT_FLAGS: '\$(inherited) -parse-as-library'
  $test_target:
    type: bundle.ui-testing
    platform: iOS
    sources:
      - "$validation/$test_target.swift"
    settings:
      base:
        GENERATE_INFOPLIST_FILE: YES
    dependencies:
      - target: ComposeFoundationAudit
schemes:
  $scheme:
    build:
      targets:
        ComposeFoundationAudit: all
        $test_target: [test]
    test:
      targets: [$test_target]
YAML
xcodegen generate --spec project.yml
xcrun simctl bootstatus "$device" -b | tee simulator-boot.log
xcodebuild test -project "$scheme.xcodeproj" -scheme "$scheme" \
    -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO \
    "-only-testing:$test_target" -derivedDataPath "$run/build" \
    -resultBundlePath "$run/tests.xcresult" CODE_SIGNING_ALLOWED=NO | tee xcodebuild.log
xcrun xcresulttool get test-results summary --path tests.xcresult > summary.json
printf 'Results: %s\n' "$run"
