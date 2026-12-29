#!/bin/bash
# scripts/snapshot_testing/run-ios-snapshot-tests.sh のテスト。xcrun と xcodebuild を偽物に差し替え、終了コードと recorded=true の有無を確かめる。
# 偽物の xcodebuild の動きは環境変数で変える: FAKE_BUILD_FAILS (1 = ビルドの失敗)・FAKE_BOOT_FAILS (1 = simulator の起動の失敗。偽物の xcrun が読む)・FAKE_MISMATCHED_LANGUAGES (テストが失敗する言語。空白区切り、all = 全言語)・
# FAKE_UNCAPTURED_LANGUAGE (2 画面のうち 1 画面だけ撮れて失敗する言語)・FAKE_WRONG_CONTEXT_LANGUAGES (Catalog を呼ぶ 2 画面のうち 1 画面だけ送る値が合って失敗する言語。空白区切り、all = 全言語で 1 画面も合わない)・FAKE_SKIPPED (1 = テストが飛ばされて成功する)
set -uo pipefail

target="$(cd "$(dirname "$0")/.." && pwd)/snapshot_testing/run-ios-snapshot-tests.sh"
failures=0
workdir="$(mktemp -d)"
trap 'rm -rf "$workdir"' EXIT
mkdir "$workdir/bin"

cat > "$workdir/bin/xcrun" <<'FAKE'
#!/bin/bash
if [ "$2" = list ]; then
  echo '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-5":[{"name":"iPhone 17 Pro","udid":"PRO"},{"name":"iPhone 17","udid":"TARGET"}]}}'
else
  echo "boot $3" >> "$FAKE_CALLS"
  [ "${FAKE_BOOT_FAILS:-}" != 1 ] || exit 1
fi
FAKE
cat > "$workdir/bin/xcodebuild" <<'FAKE'
#!/bin/bash
if [ "$1" = build-for-testing ]; then
  [ "${FAKE_BUILD_FAILS:-}" != 1 ] || exit 65
  exit 0
fi
language="$TEST_RUNNER_QUICKBUY_SNAPSHOT_LANGUAGE"
echo "test $language $*" >> "$FAKE_CALLS"
[ "${FAKE_SKIPPED:-}" != 1 ] || exit 0
echo "SNAPSHOT_CAPTURED=home.$language SCREENS=2"
[ "${FAKE_UNCAPTURED_LANGUAGE:-}" != "$language" ] || exit 65
echo "SNAPSHOT_CAPTURED=settings.$language SCREENS=2"
[ "${FAKE_WRONG_CONTEXT_LANGUAGES:-}" != all ] || exit 65
echo "CATALOG_CONTEXT_MATCHED=home.$language TOTAL=2"
case " ${FAKE_WRONG_CONTEXT_LANGUAGES:-} " in *" $language "*) exit 65 ;; esac
echo "CATALOG_CONTEXT_MATCHED=productDetail.$language TOTAL=2"
case " ${FAKE_MISMATCHED_LANGUAGES:-} " in *" $language "* | *" all "*) exit 65 ;; esac
FAKE
chmod +x "$workdir/bin/xcrun" "$workdir/bin/xcodebuild"

# 引数: ケース名 期待する終了コード 期待する recorded=true の行数 期待するテストの起動の回数 環境変数の代入...
expect() {
  local name="$1" expected="$2 $3 $4" actual
  shift 4
  : > "$workdir/calls"
  : > "$workdir/output"
  env PATH="$workdir/bin:$PATH" FAKE_CALLS="$workdir/calls" GITHUB_OUTPUT="$workdir/output" \
    SNAPSHOT_SIMULATOR_NAME="iPhone 17" SNAPSHOT_SIMULATOR_OS=26.5 TEST_RUNNER_SNAPSHOT_TESTING_RECORD=failed "$@" \
    bash "$target" > "$workdir/log" 2>&1
  actual="$? $(grep -c '^recorded=true$' "$workdir/output") $(grep -c '^test ' "$workdir/calls")"
  if [ "$actual" = "$expected" ]; then
    echo "PASS $name"
  else
    echo "FAIL $name (終了コード・recorded・起動の回数: 期待 $expected / 実際 $actual)"
    failures=$((failures + 1))
  fi
}

expect "全言語が一致すれば成功する" 0 0 9
if grep -q 'boot TARGET' "$workdir/calls" && [ "$(grep -c 'id=TARGET' "$workdir/calls")" -eq 9 ] &&
  grep -q '^test pt-BR .*-testLanguage pt-BR -testRegion BR' "$workdir/calls"; then
  echo "PASS 名前と版が一致する simulator で、言語と地域を渡して起動する"
else
  echo "FAIL 名前と版が一致する simulator で、言語と地域を渡して起動する"
  failures=$((failures + 1))
fi
expect "最初の言語が一致しなくても残りを実行し、失敗する" 1 1 9 FAKE_MISMATCHED_LANGUAGES=ja
expect "最後の言語だけが一致しなくても失敗する" 1 1 9 FAKE_MISMATCHED_LANGUAGES=zh-Hant
expect "全言語が一致しなければ失敗する" 1 1 9 FAKE_MISMATCHED_LANGUAGES=all
expect "撮り直しは全件を撮れれば成功する" 0 1 9 FAKE_MISMATCHED_LANGUAGES=all TEST_RUNNER_SNAPSHOT_TESTING_RECORD=all
expect "撮り直しで撮れない画面があれば、画像を取り込ませずに失敗する" 2 0 9 FAKE_MISMATCHED_LANGUAGES=all FAKE_UNCAPTURED_LANGUAGE=ko TEST_RUNNER_SNAPSHOT_TESTING_RECORD=all
expect "比較で撮れない画面があれば失敗する" 2 0 9 FAKE_UNCAPTURED_LANGUAGE=ko
expect "Catalog へ送る値だけが違えば、画像を取り込ませずに失敗する" 3 0 9 FAKE_WRONG_CONTEXT_LANGUAGES=en
expect "Catalog へ送る値が全部違っても、画像を取り込ませずに失敗する" 3 0 9 FAKE_WRONG_CONTEXT_LANGUAGES=all
expect "撮り直しでも、Catalog へ送る値が違えば画像を取り込ませずに失敗する" 3 0 9 FAKE_WRONG_CONTEXT_LANGUAGES=en TEST_RUNNER_SNAPSHOT_TESTING_RECORD=all
expect "画像の不一致と Catalog へ送る値の違いが重なったら、画像を取り込ませずに失敗する" 3 0 9 FAKE_MISMATCHED_LANGUAGES=ja FAKE_WRONG_CONTEXT_LANGUAGES=en
expect "テストが飛ばされたら、xcodebuild が成功しても失敗する" 2 0 9 FAKE_SKIPPED=1
expect "ビルドに失敗したら、撮り直しでも失敗する" 2 0 0 FAKE_BUILD_FAILS=1 TEST_RUNNER_SNAPSHOT_TESTING_RECORD=all
expect "simulator の起動に失敗したら、撮り直しでも失敗する" 2 0 0 FAKE_BOOT_FAILS=1 TEST_RUNNER_SNAPSHOT_TESTING_RECORD=all
expect "simulator の版が無ければ失敗する" 2 0 0 SNAPSHOT_SIMULATOR_OS=26.4
expect "simulator の名前が無ければ失敗する" 2 0 0 SNAPSHOT_SIMULATOR_NAME="iPhone 16"
expect "simulator の名前が空なら失敗する" 2 0 0 SNAPSHOT_SIMULATOR_NAME=
expect "simulator の版が空なら失敗する" 2 0 0 SNAPSHOT_SIMULATOR_OS=

[ "$failures" -eq 0 ] || exit 1
