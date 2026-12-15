#!/usr/bin/env bash
set -euo pipefail

device=${1:?Usage: verify_code_block_copy_ios.sh SIMULATOR_UDID OUTPUT_DIRECTORY}
output=${2:?Provide an output directory}
validation=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
swiftui=$(dirname "$validation")
mkdir -p "$output"
output=$(cd "$output" && pwd)
run=$(mktemp -d "$output/code-block-copy.XXXXXX")
cd "$run"
xcodebuild -version > environment.txt
cat > project.yml <<YAML
name: CodeBlockCopyAudit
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
  CodeBlockCopyUITests:
    type: bundle.ui-testing
    platform: iOS
    sources:
      - "$validation/CodeBlockCopyUITests.swift"
    settings:
      base:
        GENERATE_INFOPLIST_FILE: YES
    dependencies:
      - target: ComposeFoundationAudit
schemes:
  CodeBlockCopyAudit:
    build:
      targets:
        ComposeFoundationAudit: all
        CodeBlockCopyUITests: [test]
    test:
      targets: [CodeBlockCopyUITests]
YAML
xcodegen generate --spec project.yml
xcrun simctl bootstatus "$device" -b | tee simulator-boot.log
xcodebuild test -project CodeBlockCopyAudit.xcodeproj -scheme CodeBlockCopyAudit \
    -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO \
    -only-testing:CodeBlockCopyUITests -derivedDataPath "$run/build" \
    -resultBundlePath "$run/tests.xcresult" CODE_SIGNING_ALLOWED=NO | tee xcodebuild.log
xcrun xcresulttool get test-results summary --path tests.xcresult > summary.json
printf 'Results: %s\n' "$run"
