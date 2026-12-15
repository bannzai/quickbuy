#!/bin/bash
# GitHub Actions のキャッシュに保存する前のビルドの中間成果物 (DerivedData) から、Firebase の設定ファイル
# (GoogleService-Info.plist。restore-google-service-info-plist.sh が secret から書き出し、ビルドが .app に写す) を消す。
#
# このリポジトリは public で、フォークからの PR の workflow もデフォルトブランチのキャッシュを復元できる
# (https://docs.github.com/en/actions/reference/workflows-and-actions/dependency-caching の「Restrictions for accessing a cache」)。
# そのため、キャッシュに設定ファイルを残すと第三者が読み出せる (https://github.com/bannzai/quickbuy/issues/114 )。
#
# 使い方: remove-google-service-info-plist-from-build-cache.sh <保存するディレクトリ> <書き出した設定ファイル>
# 1. <保存するディレクトリ> の下の GoogleService-Info.plist という名前のファイルを、<保存するディレクトリ>/SourcePackages の下を除いてすべて消す
# 2. 名前を変えて写された分が残っていないかを、<書き出した設定ファイル> の API_KEY の値を含むファイルを探して確かめる
#    (GOOGLE_APP_ID はリポジトリで管理するファイルにも書かれているため、探す値に使わない)
# 終了コード: 0 = 消して、値を含むファイルも無い / 1 = 値を含むファイルが残っている、保存するディレクトリに読めないファイルがある、または引数・設定ファイルが読めない。
# 1 の時はキャッシュを保存しない (呼び出し側の step が失敗し、保存の step は動かない)
# テスト: scripts/test/test-remove-google-service-info-plist-from-build-cache.sh
# 何度実行しても、消した後の状態は同じ。
# public リポジトリの run ログに中身を出さないよう、見つけたファイルのパスだけを出す。
set -euo pipefail

target_dir="${1:?保存するディレクトリを 1 つ目の引数に渡す}"
source_plist="${2:?書き出した設定ファイルを 2 つ目の引数に渡す}"

if [ ! -d "$target_dir" ]; then
  echo "保存するディレクトリ $target_dir が無い" >&2
  exit 1
fi

# plutil は macOS にしか無く、テストを ubuntu の runner (ci-test.yml の shell-test) で回すため、python3 の plistlib で読む
# -I は、作業ディレクトリ (checkout したリポジトリのルート) に置かれた plistlib.py を読まないため
api_key="$(python3 -I -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1], "rb")).get("API_KEY", ""))' "$source_plist" 2>/dev/null)" || api_key=""
if [ -z "$api_key" ]; then
  echo "$source_plist から API_KEY を読めない。残っていないかを確かめられないため止める" >&2
  exit 1
fi
# GitHub Actions では値を runner に登録し、この後どこかでログに出ても *** に置き換えさせる
# (https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-commands の「Masking a value in a log」)。
# 手元の端末では登録の行がそのまま値を表示するため、GitHub Actions の中でだけ出す
if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
  echo "::add-mask::$api_key"
fi

# SourcePackages は Swift Package の checkout で、firebase-ios-sdk が自分のテスト用の同名のファイルを持つ
# (2026-12-09 の run 48400832706 で 9 個消していた)。checkout の中身を変えると Swift Package Manager が
# 変更のある checkout として扱い得るため消さない。中身が API_KEY を含めば下の検査で止まる。
# find の -delete は -depth を伴い、-depth の下では -prune が効かない (man find)。-delete と -prune を組むと、
# ubuntu (GNU find) では exit 0 で終わらず (run 48407959269)、macOS (BSD find) では checkout の下も消した (run 48407796875)。
# そのため -exec rm で消す
find "$target_dir" -path "$target_dir/SourcePackages" -prune -o -type f -name 'GoogleService-Info.plist' -print -exec rm -f -- {} +

# grep は一致があっても、読めないファイルがあれば exit 2 で終わる。一致の有無は出力で、読み切れたかは exit code で見る
grep_status=0
leftovers="$(grep -rlF -- "$api_key" "$target_dir")" || grep_status=$?
if [ -n "$leftovers" ]; then
  echo "設定ファイルの API_KEY を含むファイルが残っている。キャッシュに保存しない:" >&2
  echo "$leftovers" >&2
  exit 1
fi
if [ "$grep_status" -ne 1 ]; then
  echo "$target_dir に読めないファイルがあり、API_KEY を含むファイルが無いと確かめきれない (grep の exit code: $grep_status)。キャッシュに保存しない" >&2
  exit 1
fi
echo "$target_dir に設定ファイルの API_KEY を含むファイルは無い"
