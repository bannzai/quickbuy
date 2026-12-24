#!/bin/bash
# 画面の snapshot テスト (QuickBuyTests/ScreenSnapshotTests.swift) を、アプリが対応する 9 言語で 1 言語ずつ実行する。
#
# 言語ごとにテストのプロセスを起動し直すのは、関数が返す文言の言語 (Shared/AppTextLocale.swift の appTextLocale) が起動した時の言語で決まり、
# SwiftUI の locale の差し替えでは変わらないため。ビルドは 1 回だけ行う。
#
# 入力: 環境変数 SNAPSHOT_SIMULATOR_NAME (simulator の名前)・SNAPSHOT_SIMULATOR_OS (iOS の版)。TEST_RUNNER_SNAPSHOT_TESTING_RECORD は
#   all = 比べずに全件を撮り直す / failed = 比べて、一致しなかった画像だけを撮り直す
# 終了コード: 0 = 全言語が基準画像と一致 / 1 = 一致しない・基準画像が無い・撮り直した言語がある (swift-snapshot-testing は撮り直しを失敗として報告する) /
#   simulator が見つからない時も 1 / ビルドの失敗は xcodebuild の終了コード
# 途中の言語が失敗しても、残りの言語を実行してから終える (1 回の実行で全言語の画像を見られるようにするため)。
set -euo pipefail

: "${SNAPSHOT_SIMULATOR_NAME:?環境変数 SNAPSHOT_SIMULATOR_NAME が空}" "${SNAPSHOT_SIMULATOR_OS:?環境変数 SNAPSHOT_SIMULATOR_OS が空}"
cd "$(dirname "$0")/../.."

simulator_id=$(xcrun simctl list devices available --json | jq -r \
  --arg runtime "com.apple.CoreSimulator.SimRuntime.iOS-${SNAPSHOT_SIMULATOR_OS//./-}" --arg name "$SNAPSHOT_SIMULATOR_NAME" \
  '[.devices[$runtime][]? | select(.name == $name)][0].udid // empty')
if [ -z "$simulator_id" ]; then
  echo "simulator が見つからない: $SNAPSHOT_SIMULATOR_NAME (iOS $SNAPSHOT_SIMULATOR_OS)" >&2
  exit 1
fi

xcodebuild_arguments=(-project QuickBuy.xcodeproj -scheme QuickBuy -destination "platform=iOS Simulator,id=$simulator_id" CODE_SIGNING_ALLOWED=NO)
xcodebuild build-for-testing "${xcodebuild_arguments[@]}"
# 言語ごとの xcodebuild に simulator の起動と終了を繰り返させないため、先に起動しておく (起動済みなら何もしない)
xcrun simctl bootstatus "$simulator_id" -b

failed_languages=()
# 言語:地域。地域は日付の書き方に効くため、言語ごとに固定する
for language_and_region in ja:JP en:US es:ES fr:FR de:DE pt-BR:BR ko:KR zh-Hans:CN zh-Hant:TW; do
  language="${language_and_region%%:*}"
  echo "=== snapshot: $language ==="
  TEST_RUNNER_QUICKBUY_SNAPSHOT_LANGUAGE="$language" xcodebuild test-without-building "${xcodebuild_arguments[@]}" \
    -only-testing:QuickBuyTests/ScreenSnapshotTests \
    -parallel-testing-enabled NO -collect-test-diagnostics never \
    -testLanguage "$language" -testRegion "${language_and_region#*:}" || failed_languages+=("$language")
done

if [ "${#failed_languages[@]}" -gt 0 ]; then
  echo "基準画像と一致しなかったか、撮り直した言語: ${failed_languages[*]}" >&2
  exit 1
fi
