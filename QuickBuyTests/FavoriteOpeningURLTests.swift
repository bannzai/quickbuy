import Foundation
import Testing
@testable import QuickBuy

/// 保存済みのお気に入りから組み立てる開く URL が、決まった形であることを確かめる。
/// Shopify の店の商品は店のドメイン・商品バリアントの ID・個数だけからなる購入画面の URL、Amazon の商品は ASIN・個数・運営者のアソシエイトの ID だけからなるカートに入れる画面の URL。
struct FavoriteOpeningURLTests {
    /// 文言と開く場所のテストに使う Shopify の店の商品。
    private let shopifyProduct = Favorite.Product.shopify(ShopifyProduct(shopDomain: "mori-coffee.example", variantID: "70881412"))
    /// 文言と開く場所のテストに使う Amazon の商品。
    private let amazonProduct = Favorite.Product.amazon(AmazonProduct(asin: "B00EXAMPLE"))

    /// 商品と個数だけを指定したお気に入りを返す。
    private func favorite(quantity: Int, product: Favorite.Product) -> Favorite {
        Favorite(id: UUID(), name: "コーヒー豆", imageURL: nil, quantity: quantity, product: product, reminder: nil)
    }

    /// Shopify の商品は、保存した個数を店のカートに足す URL になる。
    @Test func Shopifyの商品は個数分をカートに足すURLになる() {
        #expect(
            openingURL(favorite: favorite(quantity: 2, product: .shopify(ShopifyProduct(shopDomain: "mori-coffee.example", variantID: "70881412"))))?.absoluteString
                == "https://mori-coffee.example/cart/add?id=70881412&quantity=2"
        )
    }

    /// 個数を変えると URL の個数も変わる (個数が固定値になっていない)。
    @Test func 個数を変えるとURLの個数も変わる() {
        #expect(
            openingURL(favorite: favorite(quantity: 5, product: .shopify(ShopifyProduct(shopDomain: "mori-coffee.example", variantID: "70881412"))))?.absoluteString
                == "https://mori-coffee.example/cart/add?id=70881412&quantity=5"
        )
    }

    /// 店のドメインがホスト名の形でない (パスを含む)・商品バリアントの ID が数字だけでない・個数が 0 のお気に入りでは URL を返さない。
    @Test(arguments: [
        ("mori-coffee.example/evil", "70881412", 1),
        ("mori-coffee.example", "70881412:9", 1),
        ("mori-coffee.example", "70881412", 0),
    ])
    func 組み立てられない値ではURLを返さない(shopDomain: String, variantID: String, quantity: Int) {
        #expect(openingURL(favorite: favorite(quantity: quantity, product: .shopify(ShopifyProduct(shopDomain: shopDomain, variantID: variantID)))) == nil)
    }

    /// Amazon の商品は、www.amazon.co.jp のカートに入れる画面の URL になる。選んだ個数と運営者のアソシエイトの ID を付ける。
    @Test func Amazonの商品はカートに入れる画面のURLになる() {
        #expect(
            openingURL(favorite: favorite(quantity: 3, product: .amazon(AmazonProduct(asin: "B00EXAMPLE"))))?.absoluteString
                == "https://www.amazon.co.jp/gp/aws/cart/add.html?ASIN.1=B00EXAMPLE&Quantity.1=3&AssociateTag=affiliategene-22"
        )
    }

    /// ASIN の形でない保存値 (9 文字・小文字・パスを含む) の Amazon の商品では URL を返さない。
    @Test(arguments: ["B00EXAMPL", "b00example", "B00EXAMPLE/../cart"])
    func ASINの形でない保存値ではURLを返さない(asin: String) {
        #expect(openingURL(favorite: favorite(quantity: 1, product: .amazon(AmazonProduct(asin: asin)))) == nil)
    }

    /// Shopify の店の商品はアプリの中の購入画面で開くため、アプリの外で開く URL を返さない。Amazon の商品だけが、カートに入れる画面の URL をアプリの外で開く。
    @Test func アプリの外で開くのはAmazonの商品だけ() {
        #expect(externalBrowserURL(favorite: favorite(quantity: 1, product: shopifyProduct)) == nil)
        #expect(externalBrowserURL(favorite: favorite(quantity: 1, product: amazonProduct))?.absoluteString == "https://www.amazon.co.jp/gp/aws/cart/add.html?ASIN.1=B00EXAMPLE&Quantity.1=1&AssociateTag=affiliategene-22")
        #expect(externalBrowserURL(favorite: favorite(quantity: 1, product: .amazon(AmazonProduct(asin: "B00EXAMPL")))) == nil)
    }

    /// Amazon の商品を開くと、待っている前の購入画面の求めは最新でなくなり、カートに入れる画面だけをアプリの外で開く。
    @Test func Amazonの商品を開くと待っている購入画面の求めは最新でなくなる() {
        var purchaseScreenRequests = PurchaseScreenRequests()
        let pendingRequestID = purchaseScreenRequests.beginRequest()
        var externalURLTexts: [String] = []
        var openedRequestIDs: [UUID] = []
        routeFavoriteOpening(
            favorite: favorite(quantity: 1, product: amazonProduct),
            purchaseScreenRequests: &purchaseScreenRequests,
            openInExternalBrowser: { externalURLTexts.append($0.absoluteString) },
            openPurchaseScreen: { openedRequestIDs.append($0) }
        )
        #expect(!purchaseScreenRequests.isLatest(requestID: pendingRequestID))
        #expect(externalURLTexts == ["https://www.amazon.co.jp/gp/aws/cart/add.html?ASIN.1=B00EXAMPLE&Quantity.1=1&AssociateTag=affiliategene-22"])
        #expect(openedRequestIDs.isEmpty)
    }

    /// Shopify の店の商品を開くと、アプリの中の購入画面だけを最新の求めの識別子で開き、待っている前の購入画面の求めは最新でなくなる。
    @Test func Shopifyの商品はアプリの中の購入画面だけを最新の求めで開く() throws {
        var purchaseScreenRequests = PurchaseScreenRequests()
        let pendingRequestID = purchaseScreenRequests.beginRequest()
        var externalURLTexts: [String] = []
        var openedRequestIDs: [UUID] = []
        routeFavoriteOpening(
            favorite: favorite(quantity: 1, product: shopifyProduct),
            purchaseScreenRequests: &purchaseScreenRequests,
            openInExternalBrowser: { externalURLTexts.append($0.absoluteString) },
            openPurchaseScreen: { openedRequestIDs.append($0) }
        )
        #expect(openedRequestIDs.count == 1)
        #expect(try purchaseScreenRequests.isLatest(requestID: #require(openedRequestIDs.first)))
        #expect(!purchaseScreenRequests.isLatest(requestID: pendingRequestID))
        #expect(externalURLTexts.isEmpty)
    }

    // MARK: - 最後にカートインした日の文言

    /// 東京の time zone のグレゴリオ暦。日付の区切りを runner の time zone (UTC) によらず決めるため。
    private var tokyoCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar
    }

    /// 最後にカートインした日時 2026-11-20 03:00:00 UTC (東京の 11 月 20 日)。
    private let lastCartInAt = Date(timeIntervalSince1970: 1_795_143_600)
    /// 文言を出す日時 2026-11-28 00:00:00 UTC (`lastCartInAt` と同じ年)。
    private let now = Date(timeIntervalSince1970: 1_795_824_000)
    /// 前の年に最後にカートインした日時 2025-11-20 03:00:00 UTC (東京の 2025 年 11 月 20 日)。
    private let lastYearCartInAt = Date(timeIntervalSince1970: 1_763_607_600)

    /// 同じ年は月と日だけ、違う年は年も、言語と地域の書き方で出す。前置きは「前回のカートイン」の訳。
    @Test(arguments: [
        ("ja", "JP", "前回のカートイン 11月20日", "前回のカートイン 2025年11月20日"),
        ("en", "US", "Last added to cart Nov 20", "Last added to cart Nov 20, 2025"),
        ("en", "GB", "Last added to cart 20 Nov", "Last added to cart 20 Nov 2025"),
    ])
    func 最後にカートインした日は同じ年なら年を出さない(languageCode: String, regionCode: String, sameYearText: String, otherYearText: String) {
        let locale = Locale(identifier: languageCode)
        #expect(lastCartInText(product: shopifyProduct, lastCartInAt: lastCartInAt, now: now, calendar: tokyoCalendar, locale: locale, region: Locale.Region(regionCode)) == sameYearText)
        #expect(lastCartInText(product: shopifyProduct, lastCartInAt: lastYearCartInAt, now: now, calendar: tokyoCalendar, locale: locale, region: Locale.Region(regionCode)) == otherYearText)
    }

    /// 日付の区切りは渡した calendar の time zone で数える (UTC では 11 月 19 日の 2026-11-19 20:00:00 UTC は、東京では 11 月 20 日)。
    @Test func 日付は渡したcalendarのtimezoneで数える() {
        #expect(
            lastCartInText(product: shopifyProduct, lastCartInAt: Date(timeIntervalSince1970: 1_795_118_400), now: now, calendar: tokyoCalendar, locale: Locale(identifier: "ja"), region: Locale.Region("JP"))
                == "前回のカートイン 11月20日"
        )
    }

    /// 年の境目は渡した calendar の time zone で数える。now は東京の 2026-01-01 12:00 (2026-01-01 03:00:00 UTC)。
    /// 東京の 2025-12-31 23:59:59 (2025-12-31 14:59:59 UTC) は前の年なので年を出し、
    /// 東京の 2026-01-01 00:00:00 (UTC では 2025-12-31 15:00:00) は同じ年なので年を出さない。
    @Test func 年の境目は渡したcalendarのtimezoneで数える() {
        let newYearNow = Date(timeIntervalSince1970: 1_767_236_400)
        #expect(
            lastCartInText(product: shopifyProduct, lastCartInAt: Date(timeIntervalSince1970: 1_767_193_199), now: newYearNow, calendar: tokyoCalendar, locale: Locale(identifier: "ja"), region: Locale.Region("JP"))
                == "前回のカートイン 2025年12月31日"
        )
        #expect(
            lastCartInText(product: shopifyProduct, lastCartInAt: Date(timeIntervalSince1970: 1_767_193_200), now: newYearNow, calendar: tokyoCalendar, locale: Locale(identifier: "ja"), region: Locale.Region("JP"))
                == "前回のカートイン 1月1日"
        )
    }

    /// 地域を渡さない時は、言語に付いた地域の書き方で出す (en-GB は日・月の順、en-US は月・日の順)。
    @Test(arguments: [
        ("en-GB", "Last added to cart 20 Nov"),
        ("en-US", "Last added to cart Nov 20"),
    ])
    func 地域を渡さない時は言語に付いた地域の書き方で出す(localeIdentifier: String, expectedText: String) {
        #expect(lastCartInText(product: shopifyProduct, lastCartInAt: lastCartInAt, now: now, calendar: tokyoCalendar, locale: Locale(identifier: localeIdentifier), region: nil) == expectedText)
    }

    /// 9 つの言語のどれでも、文言は日本語の前置きのまま出ず、同じ年は年の数字を含まず、違う年は年の数字を含む。
    /// 開いた時刻で支払いを終えたかは問わないため、購入に当たる語 (各言語の「購入」「買う」の語。最後に購入した日の文言 `lastPurchasedText` が使う) を含まない。
    @Test(arguments: ["ja", "en", "es", "fr", "de", "pt-BR", "ko", "zh-Hans", "zh-Hant"])
    func 九つの言語で年の有無と購入に当たる語が無いこと(localeIdentifier: String) {
        let locale = Locale(identifier: localeIdentifier)
        let sameYearText = lastCartInText(product: shopifyProduct, lastCartInAt: lastCartInAt, now: now, calendar: tokyoCalendar, locale: locale, region: nil)
        let otherYearText = lastCartInText(product: shopifyProduct, lastCartInAt: lastYearCartInAt, now: now, calendar: tokyoCalendar, locale: locale, region: nil)
        #expect(!sameYearText.contains("2026"), "\(sameYearText)")
        #expect(otherYearText.contains("2025"), "\(otherYearText)")
        #expect(localeIdentifier == "ja" || !sameYearText.contains("前回のカートイン"), "\(sameYearText)")
        for purchaseWord in ["購入", "買", "purchase", "buy", "bought", "compra", "achat", "acheté", "kauf", "gekauft", "구매", "구입", "购买", "購買"] {
            #expect(!sameYearText.lowercased().contains(purchaseWord), "\(localeIdentifier): \(sameYearText)")
        }
    }

    /// Amazon の商品の最後にカートインした日は、9 つの言語のどれでも Amazon で開いた日と読め、カートに入れた・購入したと読める語を含まない (開いただけでは商品はカートに入らない)。
    @Test(arguments: [
        ("ja", "前回 Amazon で開いた日 11月20日"),
        ("en", "Last opened in Amazon Nov 20"),
        ("es", nil), ("fr", nil), ("de", nil), ("pt-BR", nil), ("ko", nil), ("zh-Hans", nil), ("zh-Hant", nil),
    ] as [(String, String?)])
    func Amazonの商品はAmazonで開いた日と書く(localeIdentifier: String, expectedText: String?) {
        let locale = Locale(identifier: localeIdentifier)
        let amazonText = lastCartInText(product: amazonProduct, lastCartInAt: lastCartInAt, now: now, calendar: tokyoCalendar, locale: locale, region: nil)
        #expect(expectedText == nil || amazonText == expectedText, "\(amazonText)")
        #expect(amazonText.contains("Amazon"), "\(amazonText)")
        #expect(localeIdentifier == "ja" || !amazonText.contains("前回"), "\(amazonText)")
        #expect(amazonText != lastCartInText(product: shopifyProduct, lastCartInAt: lastCartInAt, now: now, calendar: tokyoCalendar, locale: locale, region: nil))
        for cartOrPurchaseWord in ["カート", "cart", "carrito", "panier", "warenkorb", "einkaufswagen", "carrinho", "장바구니", "购物车", "購物車", "購入", "purchase", "bought", "compra", "achat", "gekauft", "구매", "购买", "購買"] {
            #expect(!amazonText.lowercased().contains(cartOrPurchaseWord), "\(localeIdentifier): \(amazonText)")
        }
    }

    /// 確認を出すボタンと確認の見出しの文言は、Shopify の店の商品は購入画面、Amazon の商品はカートに入れる画面を開くと読める。
    @Test func ボタンと確認の文言は店ごとに変わる() {
        let shopifyFavorite = favorite(quantity: 1, product: shopifyProduct)
        let amazonFavorite = favorite(quantity: 1, product: amazonProduct)
        #expect(cartInButtonTitle(favorite: shopifyFavorite, locale: Locale(identifier: "ja")) == "カートイン")
        #expect(cartInButtonTitle(favorite: amazonFavorite, locale: Locale(identifier: "ja")) == "Amazon で開く")
        #expect(cartInConfirmationTitle(favorite: shopifyFavorite, locale: Locale(identifier: "ja")) == "購入画面を開きますか？")
        #expect(cartInConfirmationTitle(favorite: amazonFavorite, locale: Locale(identifier: "ja")) == "Amazon のカートに入れる画面を開きますか？")
    }
}
