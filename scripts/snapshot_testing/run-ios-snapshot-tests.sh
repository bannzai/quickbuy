#!/bin/bash
# 画面の snapshot テスト (QuickBuyTests/ScreenSnapshotTests.swift) を、アプリが対応する 9 言語で 1 言語ずつ実行する。
#
# 言語ごとにテストのプロセスを起動し直すのは、関数が返す文言の言語 (Shared/AppTextLocale.swift の appTextLocale) が起動した時の言語で決まり、
# SwiftUI の locale の差し替えでは変わらないため。ビルドは 1 回だけ行う。
#
# 入力: 環境変数 SNAPSHOT_DESTINATION (xcodebuild の -destination)。基準画像と比べずに撮り直す時は TEST_RUNNER_SNAPSHOT_TESTING_RECORD=all
# 終了コード: 0 = 全言語が基準画像と一致 / 1 = 一致しない・基準画像が無い・撮り直した言語がある (swift-snapshot-testing は撮り直しを失敗として報告する) /
#   ビルドの失敗は xcodebuild の終了コード
# 途中の言語が失敗しても、残りの言語を実行してから終える (1 回の実行で全言語の画像を見られるようにするため)。
set -euo pipefail

: "${SNAPSHOT_DESTINATION:?環境変数 SNAPSHOT_DESTINATION が空}"
cd "$(dirname "$0")/../.."

xcodebuild_arguments=(-project QuickBuy.xcodeproj -scheme QuickBuy -destination "$SNAPSHOT_DESTINATION" CODE_SIGNING_ALLOWED=NO)
xcodebuild build-for-testing "${xcodebuild_arguments[@]}"

failed_languages=()
# 言語:地域。地域は日付の書き方に効くため、言語ごとに固定する
for language_and_region in ja:JP en:US es:ES fr:FR de:DE pt-BR:BR ko:KR zh-Hans:CN zh-Hant:TW; do
  language="${language_and_region%%:*}"
  echo "=== snapshot: $language ==="
  TEST_RUNNER_QUICKBUY_SNAPSHOT_LANGUAGE="$language" xcodebuild test-without-building "${xcodebuild_arguments[@]}" \
    -only-testing:QuickBuyTests/ScreenSnapshotTests \
    -testLanguage "$language" -testRegion "${language_and_region#*:}" || failed_languages+=("$language")
done

if [ "${#failed_languages[@]}" -gt 0 ]; then
  echo "基準画像と一致しなかったか、撮り直した言語: ${failed_languages[*]}" >&2
  exit 1
fi
