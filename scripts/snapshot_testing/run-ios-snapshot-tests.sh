#!/bin/bash
# 画面の snapshot テスト (QuickBuyTests/ScreenSnapshotTests.swift) を、アプリが対応する 9 言語で 1 言語ずつ実行する。
#
# 言語ごとにテストのプロセスを起動し直すのは、関数が返す文言の言語 (Shared/AppTextLocale.swift の appTextLocale) が起動した時の言語で決まり、
# SwiftUI の locale の差し替えでは変わらないため。ビルドは 1 回だけ行う。
#
# 入力: 環境変数 SNAPSHOT_SIMULATOR_NAME (simulator の名前)・SNAPSHOT_SIMULATOR_OS (iOS の版)。TEST_RUNNER_SNAPSHOT_TESTING_RECORD は
#   all = 比べずに全件を撮り直す / failed = 比べて、一致しなかった画像だけを撮り直す
# 終了コード: 0 = 全言語が基準画像と一致した、または all で全件を撮り直した / 1 = 一致しない画像か基準画像の無い画像があり、撮り直した /
#   2 = 全件は撮れていない (環境変数が空・simulator が無い・ビルドの失敗・テストが飛ばされた・描画の失敗) /
#   3 = 画面が Catalog へ送る値が違ったか、確かめる前に失敗した (撮り直しでは直らないため、all でも失敗にする)
# 出力: 0 か 1 で終わり、撮り直した画像がある時だけ、環境変数 GITHUB_OUTPUT のファイルに recorded=true を書く。
#   2 で終わった時の基準画像のディレクトリには古い画像が混ざり、3 で終わった時の画像は誤った値を送る版のもののため、基準画像として取り込ませない
# 途中の言語が失敗しても、残りの言語を実行してから終える (1 回の実行で全言語の画像を見られるようにするため)。
set -euo pipefail

if [ -z "${SNAPSHOT_SIMULATOR_NAME:-}" ] || [ -z "${SNAPSHOT_SIMULATOR_OS:-}" ]; then
  echo "環境変数 SNAPSHOT_SIMULATOR_NAME か SNAPSHOT_SIMULATOR_OS が空" >&2
  exit 2
fi
cd "$(dirname "$0")/../.."

simulator_id=$(xcrun simctl list devices available --json | jq -r \
  --arg runtime "com.apple.CoreSimulator.SimRuntime.iOS-${SNAPSHOT_SIMULATOR_OS//./-}" --arg name "$SNAPSHOT_SIMULATOR_NAME" \
  '[.devices[$runtime][]? | select(.name == $name)][0].udid // empty')
if [ -z "$simulator_id" ]; then
  echo "simulator が見つからない: $SNAPSHOT_SIMULATOR_NAME (iOS $SNAPSHOT_SIMULATOR_OS)" >&2
  exit 2
fi

xcodebuild_arguments=(-project QuickBuy.xcodeproj -scheme QuickBuy -destination "platform=iOS Simulator,id=$simulator_id" CODE_SIGNING_ALLOWED=NO)
xcodebuild build-for-testing "${xcodebuild_arguments[@]}" || exit 2
# 言語ごとの xcodebuild に simulator の起動と終了を繰り返させないため、先に起動しておく (起動済みなら何もしない)
xcrun simctl bootstatus "$simulator_id" -b || exit 2

test_log=$(mktemp)
failed_languages=()
incomplete_languages=()
wrong_context_languages=()
# 言語:地域。地域は日付の書き方に効くため、言語ごとに固定する
for language_and_region in ja:JP en:US es:ES fr:FR de:DE pt-BR:BR ko:KR zh-Hans:CN zh-Hant:TW; do
  language="${language_and_region%%:*}"
  echo "=== snapshot: $language ==="
  TEST_RUNNER_QUICKBUY_SNAPSHOT_LANGUAGE="$language" xcodebuild test-without-building "${xcodebuild_arguments[@]}" \
    -only-testing:QuickBuyTests/ScreenSnapshotTests \
    -parallel-testing-enabled NO -collect-test-diagnostics never \
    -testLanguage "$language" -testRegion "${language_and_region#*:}" 2>&1 | tee "$test_log" || failed_languages+=("$language")

  # テスト (ScreenSnapshotTests.swift) が、画面を撮るたびに「SNAPSHOT_CAPTURED=<画面>.<言語> SCREENS=<画面の総数>」を出す
  captured_count=$(grep -oE "SNAPSHOT_CAPTURED=[A-Za-z]+\.$language SCREENS=" "$test_log" | sort -u | wc -l | tr -d ' ' || true)
  screen_count=$(grep -oE 'SCREENS=[0-9]+' "$test_log" | head -n 1 | cut -d= -f2 || true)
  if [ "$captured_count" != "$screen_count" ]; then
    incomplete_languages+=("$language ($captured_count/${screen_count:-不明})")
  fi

  # Catalog へ送る値が合うたびに「CATALOG_CONTEXT_MATCHED=<画面>.<言語> TOTAL=<Catalog を呼ぶ画面の総数>」を出す
  matched_count=$(grep -oE "CATALOG_CONTEXT_MATCHED=[A-Za-z]+\.$language TOTAL=" "$test_log" | sort -u | wc -l | tr -d ' ' || true)
  catalog_screen_count=$(grep -oE 'TOTAL=[0-9]+' "$test_log" | head -n 1 | cut -d= -f2 || true)
  if [ "$matched_count" != "$catalog_screen_count" ]; then
    wrong_context_languages+=("$language ($matched_count/${catalog_screen_count:-不明})")
  fi
done

if [ "${#incomplete_languages[@]}" -gt 0 ]; then
  echo "全部の画面は撮れなかった言語: ${incomplete_languages[*]}" >&2
  exit 2
fi

if [ "${#wrong_context_languages[@]}" -gt 0 ]; then
  echo "画面が Catalog へ送る値が違ったか、確かめる前に失敗した言語 (合った画面の数/Catalog を呼ぶ画面の数): ${wrong_context_languages[*]}" >&2
  exit 3
fi

if [ "${#failed_languages[@]}" -gt 0 ]; then
  # GitHub Actions の外では GITHUB_OUTPUT が無く、読む後続の step も無いため捨てる
  echo "recorded=true" >> "${GITHUB_OUTPUT:-/dev/null}"
  if [ "${TEST_RUNNER_SNAPSHOT_TESTING_RECORD:-}" != all ]; then
    echo "基準画像と一致しなかった言語: ${failed_languages[*]}" >&2
    exit 1
  fi
fi
