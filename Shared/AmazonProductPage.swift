import Foundation

/// Matakau が受け取る Amazon の店のホスト。ほかの国の Amazon は受け取らない (https://github.com/bannzai/quickbuy/issues/35 で agent が決めた範囲)。
let amazonHost = "www.amazon.co.jp"

/// Amazon のカートに入れる画面の URL の `AssociateTag` に入れる、運営者の Amazon アソシエイトの ID (ストア ID)。この ID の付いたリンク経由の購入の紹介料が運営者に入る。
///
/// 値の根拠: owner の指定 (2026-12-24。https://github.com/bannzai/quickbuy/issues/145 )。
let amazonAssociateID = "affiliategene-22"

/// Amazon の商品ページの短い URL のホスト。
///
/// 2026-11-19 に `https://amzn.asia/d/8TwVTO3` へ GET した時、HTTP 301 で `Location: https://www.amazon.co.jp/dp/4065356113?ref_=cm_sw_r_cp_ud_dp_…` が返った
/// (`cm_sw_r_cp` は Amazon の共有の操作で作られたリンクを指す引数の値)。
let amazonShortURLHost = "amzn.asia"

/// 1 文字以上の文字列が ASIN の形 (ASCII の英大文字と数字だけの 10 文字) なら true を返す。
///
/// ASIN の形の出典: https://affiliate.amazon.co.jp/creatorsapi/docs/en-us/api-reference/operations/get-items の `itemIds` の説明 (ASIN は 10 文字の英数字)。
/// 書籍の ASIN は ISBN-10 と同じ値 (数字と末尾の `X`) で、この形に含まれる。小文字を含む文字列は false (呼び出し側が大文字にしてから渡す)。
func isASIN(text: String) -> Bool {
    text.utf8.count == 10 && text.utf8.allSatisfy { (UInt8(ascii: "A") ... UInt8(ascii: "Z")).contains($0) || (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains($0) }
}

/// 文字列が www.amazon.co.jp の商品ページの URL の形なら、その商品の ASIN (英大文字) を返す。形が違えば nil を返す。
///
/// 通す形は次の 3 つで、どれも後ろに `/{ref= で始まる部分}` か末尾の `/` と、`?{引数}`・`#{ページ内の位置}` が付いてもよい。引数・`ref=` の部分・ページ内の位置は読まずに落とす (アソシエイトの ID `tag` も落ちる)。ASIN の小文字は大文字にする。
/// - `https://www.amazon.co.jp[/{商品名の部分}]/dp/{ASIN}`
/// - `https://www.amazon.co.jp/gp/product/{ASIN}`
/// - `https://www.amazon.co.jp/gp/aw/d/{ASIN}`
///
/// 3 つの形はどれも、ホストのすぐ後ろに表示の言語 `/-/{言語}` (例: `/-/en`) が付いてもよい。言語は読まずに落とす。
///
/// 形式の出典: `/dp/{ASIN}` は、Amazon の短い URL の転送先 (2026-11-19 に `https://amzn.asia/d/8TwVTO3` の `Location` が `https://www.amazon.co.jp/dp/4065356113?ref_=…`) と、
/// Creators API の応答の見本の `detailPageURL` (`https://www.amazon.com/dp/0545162076?tag=…`。documents/research/2026-11-18/search-api-and-amazon-purchase-url.md)。
/// 公式の文書が無い 3 つの形は、2026-11-19 に GitHub Actions の Linux Runner の Chromium (webtunnel) で開いて確かめた:
/// `/Python-CasADi/dp/4065356113/ref=sr_1_1?keywords=casadi`・`/gp/product/4065356113`・`/gp/aw/d/4065356113` は、どれも URL を変えずに同じ商品の商品ページを表示した。
/// 表示の言語が付く形は、2026-12-24 に curl で GET して確かめた: `/-/en/dp/4873115655`・`/-/en/Readable-Code/dp/4873115655/ref=sr_1_1`・`/-/en/gp/product/4873115655`・`/-/en/gp/aw/d/4873115655`・`/-/zh/dp/4873115655`・`/-/ko/dp/4873115655`・`/-/zh_TW/dp/4873115655` は、
/// どれも転送されずに HTTP 200 で同じ商品のページを返した。英語で開いたページの `<link rel="canonical">` は `/-/en/{商品名の部分}/dp/4873115655` だった。
///
/// nil を返す入力: 印字できる ASCII 以外の文字を含む文字列、`https` 以外のスキーム、認証情報・ポートを含む URL、ホストが `amazonHost` でない URL (ほかの国の Amazon・`amazon.co.jp`・短い URL を含む)、
/// 上の形でないパス (商品名の部分が 2 つ以上・`ref=` で始まらない後ろの部分・カートの URL・検索の URL を含む)、ASIN の形でない値。
func amazonASIN(text: String) -> String? {
    amazonProductPagePath(text: text).map { $0.pathComponents[$0.asinIndex].uppercased() }
}

/// 文字列が `amazonASIN(text:)` の通す商品ページの URL なら、そのパスを `/` で区切った部分の並び (先頭の `/` の前の空の部分は除き、パーセントエンコードは戻さない) と、ASIN が入る位置を返す。形が違えば nil を返す。
private func amazonProductPagePath(text: String) -> (pathComponents: [Substring], asinIndex: Int)? {
    guard text.utf8.allSatisfy({ (0x21 ... 0x7E).contains($0) }),
          let urlComponents = URLComponents(string: text, encodingInvalidCharacters: false),
          urlComponents.scheme?.lowercased() == "https",
          urlComponents.user == nil,
          urlComponents.password == nil,
          urlComponents.port == nil,
          urlComponents.host?.lowercased() == amazonHost
    else {
        return nil
    }
    let pathComponents = Array(urlComponents.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false).dropFirst())
    guard let asinIndex = amazonProductPathASINIndex(pathComponents: pathComponents) ?? amazonLanguageProductPathASINIndex(pathComponents: pathComponents) else {
        return nil
    }
    let trailingComponents = pathComponents[(asinIndex + 1)...]
    guard isASIN(text: pathComponents[asinIndex].uppercased()),
          trailingComponents.count <= 1,
          trailingComponents.allSatisfy({ $0.isEmpty || $0.hasPrefix("ref=") })
    else {
        return nil
    }
    return (pathComponents, asinIndex)
}

/// 文字列が、商品名の部分を持つ Amazon の商品ページの URL (`https://www.amazon.co.jp[/-/{言語}]/{商品名の部分}/dp/{ASIN}`) なら、商品名の部分を読める形にして返す。
///
/// 読める形は、パーセントエンコードを戻し、`-` と空白・改行の並びを空白 1 つにして、前後の空白を落としたもの。
/// nil を返す入力: `amazonASIN(text:)` が通さない文字列 (短い URL を含む)、商品名の部分が無い URL (`/dp/{ASIN}`・`/gp/product/{ASIN}`・`/gp/aw/d/{ASIN}`)、パーセントエンコードを UTF-8 の文字に戻せない部分、`-` と空白だけの部分。
func amazonProductPageURLName(text: String) -> String? {
    guard let productPagePath = amazonProductPagePath(text: text) else {
        return nil
    }
    // 商品名の部分は、パスの先頭か、表示の言語 (`-` と言語の 2 つの部分) のすぐ後ろにある。
    let nameIndex = productPagePath.pathComponents.first == "-" ? 2 : 0
    guard productPagePath.asinIndex == nameIndex + 2, productPagePath.pathComponents[nameIndex + 1] == "dp" else {
        return nil
    }
    return productPagePath.pathComponents[nameIndex].removingPercentEncoding.flatMap { decodedName in
        let words = decodedName.split { $0 == "-" || $0.isWhitespace }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }
}

/// 商品ページの URL のパスを `/` で区切った部分の並び (先頭の `/` の前の空の部分は除く) から、ASIN が入る位置を返す。`amazonASIN(text:)` が通す 3 つの形 (表示の言語が付かない形) のどれでもなければ nil を返す。
private func amazonProductPathASINIndex(pathComponents: [Substring]) -> Int? {
    if pathComponents.starts(with: ["gp", "product"]) {
        return pathComponents.count >= 3 ? 2 : nil
    }
    if pathComponents.starts(with: ["gp", "aw", "d"]) {
        return pathComponents.count >= 4 ? 3 : nil
    }
    if pathComponents.count >= 2, pathComponents[0] == "dp" {
        return 1
    }
    if pathComponents.count >= 3, !pathComponents[0].isEmpty, pathComponents[1] == "dp" {
        return 2
    }
    return nil
}

/// 表示の言語 `/-/{言語}` が前に付いた商品ページの URL のパスの部分の並びから、ASIN が入る位置を返す。言語が付いていない時と、言語の後ろが `amazonProductPathASINIndex(pathComponents:)` の通す形でない時は nil を返す。
///
/// 言語として通すのは、英字 2 文字 (`en`) か、`_` と英字 2 文字が続く形 (`zh_TW`) だけ (実際に開いて確かめた値の形。`amazonASIN(text:)` の出典を参照)。
private func amazonLanguageProductPathASINIndex(pathComponents: [Substring]) -> Int? {
    guard pathComponents.count >= 2,
          pathComponents[0] == "-",
          pathComponents[1].wholeMatch(of: #/[A-Za-z]{2}(_[A-Za-z]{2})?/#) != nil
    else {
        return nil
    }
    return amazonProductPathASINIndex(pathComponents: Array(pathComponents.dropFirst(2))).map { $0 + 2 }
}

/// 文字列が Amazon の商品ページの短い URL (`https://amzn.asia/d/{英数字}`) の形なら URL を返す。形が違えば nil を返す。
///
/// 形式の出典: 2026-11-19 に `https://amzn.asia/d/8TwVTO3` が www.amazon.co.jp の商品ページへ転送されたこと (`amazonShortURLHost`)。
/// nil を返す入力: 印字できる ASCII 以外の文字を含む文字列、`https` 以外のスキーム、認証情報・ポート・引数を含む URL、ホストが `amazonShortURLHost` でない URL (`amzn.to` を含む)、`/d/` の後が英数字でない・空の URL。
func amazonShortURL(text: String) -> URL? {
    guard text.utf8.allSatisfy({ (0x21 ... 0x7E).contains($0) }),
          let urlComponents = URLComponents(string: text, encodingInvalidCharacters: false),
          urlComponents.scheme?.lowercased() == "https",
          urlComponents.user == nil,
          urlComponents.password == nil,
          urlComponents.port == nil,
          urlComponents.query == nil,
          urlComponents.host?.lowercased() == amazonShortURLHost
    else {
        return nil
    }
    let pathComponents = urlComponents.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
    guard pathComponents.count == 2,
          pathComponents.first == "d",
          let code = pathComponents.last,
          !code.isEmpty,
          code.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
    else {
        return nil
    }
    return URL(string: "https://\(amazonShortURLHost)/d/\(code)")
}

/// 保存済みの ASIN と個数から、Amazon の「カートに入れる」の確認の画面を開く URL `https://www.amazon.co.jp/gp/aws/cart/add.html?ASIN.1={ASIN}&Quantity.1={個数}&AssociateTag={amazonAssociateID}` を組み立てて返す。
/// ASIN の形 (`isASIN(text:)`) でない値と、1 より小さい個数では nil を返す。
///
/// 開いただけでは商品はカートに入らない。利用者が Amazon の画面のボタンを押すと、カートに入る。
///
/// URL の形式の出典: 現行の公式の文書には無い。取得できるのは 2009 年版の「「ショッピングカートに入れる」フォーム」(https://images-na.ssl-images-amazon.com/images/G/09/associates/paapi/dg/AddToCartForm.html ) だけで、
/// 予告なく止まりうる (documents/research/2026-11-18/search-api-and-amazon-purchase-url.md「カートに入れる URL」)。実際に開いて確かめた結果は次の 3 つ:
/// - 2026-11-15: owner が、ログイン済みのブラウザでアソシエイトの ID を付けて開くと「カートに入れる」の確認の画面 (商品名・数量・価格) が出て、ボタンを押すとカートに入った。ID を付けないと空のカートへ送られた
/// - 2026-12-25: owner が、実機で確認の画面が出ることを確かめた
/// - 2026-12-25: agent が、ログインしていないブラウザで開くと、Amazon のサインインの画面に移った (戻り先は `/associates/addtocart?…`)
///
/// この URL 経由の購入が紹介料の対象になるかは確かめていない (documents/DIRECTION.md「決めたこと」の 2026-12-25 の行)。
/// `ASIN.1`・`Quantity.1`・`AssociateTag` のほかの引数は付けない。返した URL は開くためだけに使い、画面の表示・共有・コピーに出さない
/// (Amazon のプログラム・ポリシー https://affiliate.amazon.co.jp/help/operating/policies が、アソシエイトの ID 付きのリンクのブックマークを利用者に勧めることを禁じているため。2026-12-24 に取得)。
func amazonCartAddURL(asin: String, quantity: Int) -> URL? {
    guard isASIN(text: asin), quantity >= 1 else {
        return nil
    }
    return URL(string: "https://\(amazonHost)/gp/aws/cart/add.html?ASIN.1=\(asin)&Quantity.1=\(quantity)&AssociateTag=\(amazonAssociateID)")
}
