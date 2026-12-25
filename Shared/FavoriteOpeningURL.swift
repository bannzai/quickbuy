import Foundation

/// 保存済みのお気に入りから、確認の後に開く URL を組み立てて返す。
///
/// 渡してよいのは、登録の画面で利用者が店のドメインを確かめて保存したお気に入りだけ (documents/adr/0003)。
/// Shopify の店の商品は、その店のカートに商品を個数分足して購入画面 (店の `/cart`) を開く URL を `shopifyCartAddURL(shopDomain:variantID:quantity:)` で組み立て、同関数が組み立てない値 (ホスト名の形でない店のドメイン等) では nil を返す。
/// Amazon の商品は、選んだ個数でカートに入れる画面の URL を `amazonCartAddURL(asin:quantity:)` で組み立て、同関数が組み立てない値 (ASIN の形でない保存値等) では nil を返す (開いただけでは商品はカートに入らない。documents/DIRECTION.md「必要な機能」)。
func openingURL(favorite: Favorite) -> URL? {
    switch favorite.product {
    case let .shopify(shopifyProduct):
        shopifyCartAddURL(shopDomain: shopifyProduct.shopDomain, variantID: shopifyProduct.variantID, quantity: favorite.quantity)
    case let .amazon(amazonProduct):
        amazonCartAddURL(asin: amazonProduct.asin, quantity: favorite.quantity)
    }
}

/// お気に入りをアプリの外のブラウザで開く URL を返す。Amazon の商品はカートに入れる画面の URL、アプリの中の購入画面で開く Shopify の店の商品と、開く URL を組み立てられないお気に入りでは nil。
///
/// Amazon のページをアプリの中の画面 (WebView) で開かない決まりのため、開く場所をこの関数の結果で分ける (.claude/rules/purchase-url.md)。
func externalBrowserURL(favorite: Favorite) -> URL? {
    switch favorite.product {
    case .shopify:
        nil
    case .amazon:
        openingURL(favorite: favorite)
    }
}

/// 指定した識別子の保存済みのお気に入りを開く時に呼び、開く URL を返す。一覧の確認の「開く」と、通知 (リマインドの通知・ウィジェットの「カートイン」の確認の通知) のタップが使う。
///
/// 開く時は、最後にカートインした日時を `now` にし、リマインドを設定しているお気に入りでは日数を数え始めた日時も `now` に書き換えて保存する (`recordFavoriteCartIn(id:now:fileURL:)`)。
/// その識別子のお気に入りが保存されていない時と、開く URL を組み立てられない時は、何も書かずに nil を返す (呼び出し側は何も開かない)。
func openingURL(favoriteID: UUID, now: Date, fileURL: URL) throws -> URL? {
    guard let favoriteOpeningURL = try loadFavorites(fileURL: fileURL).first(where: { $0.id == favoriteID }).flatMap(openingURL(favorite:)) else {
        return nil
    }
    try recordFavoriteCartIn(id: favoriteID, now: now, fileURL: fileURL)
    return favoriteOpeningURL
}

/// 一覧の行と編集の画面に出す、最後にカートインした日の文言を `locale` の言語で返す。Shopify の店の商品は「前回のカートイン 11月20日」、Amazon の商品は「前回 Amazon で開いた日 11月20日」の形。
///
/// Amazon のカートに入れる画面は、開いただけでは商品がカートに入らないため、`cartInButtonTitle(favorite:locale:)` と同じくカートに入れると読める文言を使わない。
/// 日付の書き方は `favoriteDateText(date:now:calendar:locale:region:)`。開いた時刻で、支払いを終えたかは問わないため、文言に購入に当たる語を使わない (購入は `lastPurchasedText`)。
func lastCartInText(product: Favorite.Product, lastCartInAt: Date, now: Date, calendar: Calendar, locale: Locale, region: Locale.Region?) -> String {
    let lastCartInDateText = favoriteDateText(date: lastCartInAt, now: now, calendar: calendar, locale: locale, region: region)
    return switch product {
    case .shopify:
        String(localized: LocalizedStringResource("前回のカートイン \(lastCartInDateText)", locale: locale))
    case .amazon:
        String(localized: LocalizedStringResource("前回 Amazon で開いた日 \(lastCartInDateText)", locale: locale))
    }
}

/// 一覧の行と編集の画面に出す、最後に購入した日の文言 (例: 「前回の購入 11月20日」) を `locale` の言語で返す。
///
/// 日付の書き方は `favoriteDateText(date:now:calendar:locale:region:)`。
func lastPurchasedText(lastPurchasedAt: Date, now: Date, calendar: Calendar, locale: Locale, region: Locale.Region?) -> String {
    String(localized: LocalizedStringResource(
        "前回の購入 \(favoriteDateText(date: lastPurchasedAt, now: now, calendar: calendar, locale: locale, region: region))",
        locale: locale
    ))
}

/// お気に入りの日時 (最後にカートインした日時・最後に購入した日時) の日付を、`locale` の言語と `region` の地域の書き方の月と日で返す。
///
/// `date` が `now` と違う年の時は年も出す。年と日付の区切りは `calendar` (とその time zone) で数える。
func favoriteDateText(date: Date, now: Date, calendar: Calendar, locale: Locale, region: Locale.Region?) -> String {
    // 地域を渡さない時は、言語に付いた地域 (pt-BR の BR 等) の書き方にする。
    let dateFormatStyle = Date.FormatStyle(
        locale: Locale(languageCode: locale.language.languageCode, script: locale.language.script, languageRegion: region ?? locale.language.region),
        calendar: calendar,
        timeZone: calendar.timeZone
    ).month().day()
    return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? dateFormatStyle : dateFormatStyle.year())
}

/// 一覧とウィジェットの行の、確認を出すボタンの文言を `locale` の言語で返す。Shopify の店の商品は「カートイン」、Amazon の商品は「Amazon で開く」。
///
/// Amazon のカートに入れる画面は、開いただけでは商品がカートに入らないため、カートに入れると読める文言を使わない (https://github.com/bannzai/quickbuy/issues/35 で agent が決めた文言)。
func cartInButtonTitle(favorite: Favorite, locale: Locale) -> String {
    switch favorite.product {
    case .shopify:
        String(localized: LocalizedStringResource("カートイン", locale: locale))
    case .amazon:
        String(localized: LocalizedStringResource("Amazon で開く", locale: locale))
    }
}

/// 一覧の確認と、ウィジェットの確認の通知の見出しを `locale` の言語で返す。Shopify の店の商品は「購入画面を開きますか？」、Amazon の商品は「Amazon のカートに入れる画面を開きますか？」。
///
/// 用語「購入画面」は Amazon のカートに入れる画面を含まない (documents/DIRECTION.md「用語」)。
func cartInConfirmationTitle(favorite: Favorite, locale: Locale) -> String {
    switch favorite.product {
    case .shopify:
        String(localized: LocalizedStringResource("購入画面を開きますか？", locale: locale))
    case .amazon:
        String(localized: LocalizedStringResource("Amazon のカートに入れる画面を開きますか？", locale: locale))
    }
}
