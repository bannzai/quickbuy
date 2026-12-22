#!/bin/bash
# scripts/remove-google-service-info-plist-from-build-cache.sh のテスト。
# 一時ディレクトリに DerivedData に似た木と設定ファイルを作って実行する。
set -uo pipefail

script_path="$(cd "$(dirname "$0")/.." && pwd)/remove-google-service-info-plist-from-build-cache.sh"
failures=0
# CI (shell-test) は GITHUB_ACTIONS=true で動き、スクリプトが値を伏せる登録の行を出す。その行を確かめるケース以外は、
# 手元と同じ条件で「値を出さない」を確かめるため外す
unset GITHUB_ACTIONS

# 条件が真なら PASS、偽なら FAIL を出して数える。
check() {
  local name="$1"
  shift
  if "$@"; then
    echo "PASS $name"
  else
    # ::error:: は GitHub Actions の注釈になり、ログを開かずに落ちたケースを読める
    echo "::error::FAIL $name"
    failures=$((failures + 1))
  fi
}

# API_KEY の値 marker-api-key-5d81 は、ログに出ていないかを下で探す印
plist="<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">
<plist version=\"1.0\"><dict><key>API_KEY</key><string>marker-api-key-5d81</string><key>GOOGLE_APP_ID</key><string>1:0:ios:0</string></dict></plist>"

# 新しい一時ディレクトリに、設定ファイル (source.plist) と、それを .app と appex に写した DerivedData を作ってパスを返す。
make_workdir() {
  local workdir app
  workdir="$(mktemp -d)"
  printf '%s' "$plist" > "$workdir/source.plist"
  app="$workdir/DerivedData/Build/Products/Debug-iphonesimulator/QuickBuy.app"
  mkdir -p "$app/PlugIns/QuickBuyWidget.appex" "$workdir/DerivedData/Build/Intermediates.noindex"
  cp "$workdir/source.plist" "$app/GoogleService-Info.plist"
  cp "$workdir/source.plist" "$app/PlugIns/QuickBuyWidget.appex/GoogleService-Info.plist"
  printf 'app-info' > "$app/Info.plist"
  printf 'binary' > "$app/QuickBuy"
  # 名前が似ているが別のファイル (消さない側)
  printf 'other' > "$app/GoogleService-Info.plist.json"
  printf 'other' > "$app/MyGoogleService-Info.plist"
  # Swift Package の checkout が持つ同名のテスト用ファイル (中身は書き出した設定ファイルと別。消さない側)
  mkdir -p "$workdir/DerivedData/SourcePackages/checkouts/firebase-ios-sdk/Tests"
  printf 'sdk-test-plist' > "$workdir/DerivedData/SourcePackages/checkouts/firebase-ios-sdk/Tests/GoogleService-Info.plist"
  echo "$workdir"
}

# 正常系: 設定ファイルの名前のファイルを .app と appex の両方から消し、ほかのファイルは残して exit 0
workdir="$(make_workdir)"
app="$workdir/DerivedData/Build/Products/Debug-iphonesimulator/QuickBuy.app"
output="$(bash "$script_path" "$workdir/DerivedData" "$workdir/source.plist" 2>&1)"
status=$?
check "設定ファイルを消せたら exit 0" test "$status" -eq 0
check ".app の設定ファイルを消す" test ! -e "$app/GoogleService-Info.plist"
check "appex の設定ファイルを消す" test ! -e "$app/PlugIns/QuickBuyWidget.appex/GoogleService-Info.plist"
check ".app のほかのファイルは残す" test -f "$app/Info.plist" -a -f "$app/QuickBuy"
check "名前が似ているだけのファイルは残す" test -f "$app/GoogleService-Info.plist.json" -a -f "$app/MyGoogleService-Info.plist"
check "書き出した設定ファイル自体は消さない" test -f "$workdir/source.plist"
check "Swift Package の checkout の同名のファイルは消さない" test -f "$workdir/DerivedData/SourcePackages/checkouts/firebase-ios-sdk/Tests/GoogleService-Info.plist"
check "API_KEY の値をログに出さない" bash -c '! grep -q marker-api-key-5d81 <<<"$1"' _ "$output"

# 冪等: もう一度実行しても exit 0
bash "$script_path" "$workdir/DerivedData" "$workdir/source.plist" >/dev/null 2>&1
status=$?
check "2 回目も exit 0" test "$status" -eq 0

# GitHub Actions の中では、値を伏せる登録の行を最初に 1 行だけ出し、ほかの行には値を出さない
workdir="$(make_workdir)"
cp "$workdir/source.plist" "$workdir/DerivedData/Build/Intermediates.noindex/copied-resource.plist"
output="$(GITHUB_ACTIONS=true bash "$script_path" "$workdir/DerivedData" "$workdir/source.plist" 2>&1)"
check "GitHub Actions では最初の行で値を伏せる登録をする" test "$(head -n 1 <<<"$output")" = "::add-mask::marker-api-key-5d81"
check "GitHub Actions でも登録の行のほかに値を出さない" bash -c '! tail -n +2 <<<"$1" | grep -q marker-api-key-5d81' _ "$output"

# 異常系: 別の名前で写された中身が残っていれば exit 1 で、パスだけを出す
workdir="$(make_workdir)"
cp "$workdir/source.plist" "$workdir/DerivedData/Build/Intermediates.noindex/copied-resource.plist"
output="$(bash "$script_path" "$workdir/DerivedData" "$workdir/source.plist" 2>&1)"
status=$?
check "API_KEY を含むファイルが残れば exit 1" test "$status" -eq 1
check "残ったファイルのパスを出す" bash -c 'grep -q "Intermediates.noindex/copied-resource.plist" <<<"$1"' _ "$output"
check "残った時も API_KEY の値をログに出さない" bash -c '! grep -q marker-api-key-5d81 <<<"$1"' _ "$output"

# 異常系: 値を含むファイルと読めないファイルが並ぶ時 (grep が一致を出しつつ exit 2 で終わる) も exit 1 で、パスを出す
# (PR #118 の観点レビュー reproduce-breakage の指摘)。root は読めないファイルも読めるため、root 以外の時だけ確かめる
if [ "$(id -u)" -ne 0 ]; then
  workdir="$(make_workdir)"
  cp "$workdir/source.plist" "$workdir/DerivedData/Build/Intermediates.noindex/copied-resource.plist"
  printf 'x' > "$workdir/DerivedData/Build/Intermediates.noindex/locked"
  chmod 000 "$workdir/DerivedData/Build/Intermediates.noindex/locked"
  output="$(bash "$script_path" "$workdir/DerivedData" "$workdir/source.plist" 2>&1)"
  status=$?
  chmod 600 "$workdir/DerivedData/Build/Intermediates.noindex/locked"
  check "読めないファイルがあっても値を含むファイルが残れば exit 1" test "$status" -eq 1
  check "読めないファイルがあっても残ったファイルのパスを出す" bash -c 'grep -q "Intermediates.noindex/copied-resource.plist" <<<"$1"' _ "$output"

  # 異常系: 値を含むファイルは無いが読めないファイルがある時は、確かめきれないので exit 1
  workdir="$(make_workdir)"
  printf 'x' > "$workdir/DerivedData/Build/Intermediates.noindex/locked"
  chmod 000 "$workdir/DerivedData/Build/Intermediates.noindex/locked"
  output="$(bash "$script_path" "$workdir/DerivedData" "$workdir/source.plist" 2>&1)"
  status=$?
  chmod 600 "$workdir/DerivedData/Build/Intermediates.noindex/locked"
  check "読めないファイルがあれば exit 1" test "$status" -eq 1
  check "読めないファイルがあれば理由を出す" bash -c 'grep -q "読めないファイルがあり" <<<"$1"' _ "$output"
else
  echo "SKIP 読めないファイルのケース (root で実行しているため)"
fi

# 異常系: 作業ディレクトリに標準ライブラリと同じ名前の plistlib.py があっても、それを読まない
# (PR #118 の観点レビュー security の指摘。置いた plistlib.py は API_KEY に別の値を返す)
workdir="$(make_workdir)"
cp "$workdir/source.plist" "$workdir/DerivedData/Build/Intermediates.noindex/copied-resource.plist"
printf '%s\n' 'def load(f):' '    return {"API_KEY": "not-the-real-key"}' > "$workdir/plistlib.py"
(cd "$workdir" && bash "$script_path" "$workdir/DerivedData" "$workdir/source.plist") >/dev/null 2>&1
status=$?
check "作業ディレクトリの plistlib.py を読まず、残ったファイルで exit 1" test "$status" -eq 1

# 異常系: Swift Package の checkout の下に設定ファイルの中身があれば、消さずに exit 1
workdir="$(make_workdir)"
cp "$workdir/source.plist" "$workdir/DerivedData/SourcePackages/checkouts/firebase-ios-sdk/Tests/GoogleService-Info.plist"
output="$(bash "$script_path" "$workdir/DerivedData" "$workdir/source.plist" 2>&1)"
status=$?
check "checkout の下に API_KEY を含むファイルがあれば exit 1" test "$status" -eq 1
check "checkout の下の残ったファイルのパスを出す" bash -c 'grep -q "SourcePackages/checkouts/firebase-ios-sdk/Tests/GoogleService-Info.plist" <<<"$1"' _ "$output"

# 異常系: 書き出した設定ファイルが無ければ、確かめられないので exit 1 で、何も消さない
workdir="$(make_workdir)"
app="$workdir/DerivedData/Build/Products/Debug-iphonesimulator/QuickBuy.app"
bash "$script_path" "$workdir/DerivedData" "$workdir/missing.plist" >/dev/null 2>&1
status=$?
check "設定ファイルが無ければ exit 1" test "$status" -eq 1
check "設定ファイルが無ければ消さない" test -f "$app/GoogleService-Info.plist"

# 異常系 (境界値): 設定ファイルが API_KEY を持たなければ exit 1
workdir="$(make_workdir)"
printf '%s' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>GOOGLE_APP_ID</key><string>1:0:ios:0</string></dict></plist>' > "$workdir/no-key.plist"
bash "$script_path" "$workdir/DerivedData" "$workdir/no-key.plist" >/dev/null 2>&1
status=$?
check "API_KEY を持たない設定ファイルなら exit 1" test "$status" -eq 1

# 異常系: 保存するディレクトリが無ければ exit 1
workdir="$(make_workdir)"
bash "$script_path" "$workdir/no-such-dir" "$workdir/source.plist" >/dev/null 2>&1
status=$?
check "保存するディレクトリが無ければ exit 1" test "$status" -eq 1

if [ "$failures" -ne 0 ]; then
  echo "FAILED: $failures"
  exit 1
fi
echo "ALL PASS"
