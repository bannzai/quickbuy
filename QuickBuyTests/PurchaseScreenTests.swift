import Foundation
import Testing
@testable import QuickBuy

/// アプリの中の購入画面で、支払いを終えたページの URL を見分けることと、見分けた時だけそのお気に入りの最後に購入した日時を保存することを確かめる。
/// 期待する URL の形の出典は `isShopifyCheckoutCompletedURL(url:)` の document コメント (本物の購入ではまだ確かめていない)。
struct PurchaseScreenTests {
    /// テストごとに別の、まだ存在しない保存先のファイルの URL を返す (テストどうしが同じファイルを読み書きしないため)。
    private func temporaryFavoritesFileURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "favorites-\(UUID().uuidString).json")
    }

    /// 購入画面を開いたお気に入りの識別子。
    private let purchasedFavoriteID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    /// 同じ保存先にある、購入画面を開いていないお気に入りの識別子。
    private let otherFavoriteID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    /// 購入画面を開いた時刻 (最後にカートインした日時とリマインドの数え始め)。2026-11-20 00:00:00 UTC。
    private let cartInAt = Date(timeIntervalSince1970: 1_795_132_800)
    /// 支払いを終えた時刻。2026-11-20 00:10:00 UTC。
    private let purchasedAt = Date(timeIntervalSince1970: 1_795_133_400)

    /// 購入画面を開いた後の状態 (最後にカートインした日時とリマインドを持ち、最後に購入した日時は無い) の 2 件を保存した保存先のファイルの URL を返す。
    private func fileURLWithCartInFavorites() throws -> URL {
        let fileURL = temporaryFavoritesFileURL()
        try saveFavorites(
            favorites: [purchasedFavoriteID, otherFavoriteID].map { favoriteID in
                Favorite(
                    id: favoriteID,
                    name: "コーヒー豆",
                    imageURL: nil,
                    quantity: 1,
                    product: .shopify(ShopifyProduct(shopDomain: "mori-coffee.example", variantID: "70881412")),
                    reminder: Reminder(intervalDays: 30, countedFrom: cartInAt),
                    lastCartInAt: cartInAt
                )
            },
            fileURL: fileURL
        )
        return fileURL
    }

    // MARK: - 支払いを終えたページの URL

    /// 決済の区切り (`checkouts` か `checkout`) の後に `thank-you` か `thank_you` があるパスは、支払いを終えたページ。
    /// 新しい決済の形 (`/checkouts/cn/{値}/…`)、店の ID が前に付く古い形、言語の区切りが前に付く形、クエリ付き、大文字を含む形を並べる。
    @Test(arguments: [
        "https://mori-coffee.example/checkouts/cn/hWN1a2/thank-you",
        "https://mori-coffee.example/checkouts/cn/hWN1a2/thank_you",
        "https://mori-coffee.example/12345678/checkouts/c0ffee/thank_you",
        "https://mori-coffee.example/ja/checkouts/cn/hWN1a2/thank-you",
        "https://mori-coffee.example/checkouts/cn/hWN1a2/thank-you?locale=ja",
        "https://mori-coffee.example/Checkouts/cn/hWN1a2/Thank-You",
        "https://shop.example/checkout/thank_you",
    ])
    func 支払いを終えたページのURLは完了とする(urlString: String) throws {
        #expect(isShopifyCheckoutCompletedURL(url: try #require(URL(string: urlString))))
    }

    /// 支払いを終える前のページ (カート・決済の途中・処理中) と、パスやホストやクエリに `thank-you` を含むが決済の区切りの無いページは完了としない。
    @Test(arguments: [
        "https://mori-coffee.example/cart",
        "https://mori-coffee.example/cart/add?id=70881412&quantity=1",
        "https://mori-coffee.example/checkouts/cn/hWN1a2",
        "https://mori-coffee.example/checkouts/cn/hWN1a2/information",
        "https://mori-coffee.example/checkouts/cn/hWN1a2/processing",
        "https://mori-coffee.example/products/thank-you",
        "https://mori-coffee.example/pages/thank_you",
        "https://thank-you.example/checkouts/cn/hWN1a2",
        "https://mori-coffee.example/checkouts/cn/hWN1a2?next=thank-you",
        "https://mori-coffee.example/checkouts/cn/hWN1a2/thank-you-note",
    ])
    func 支払いを終える前と決済の区切りの無いページは完了としない(urlString: String) throws {
        #expect(!isShopifyCheckoutCompletedURL(url: try #require(URL(string: urlString))))
    }

    // MARK: - 最後に購入した日時の保存

    /// 支払いを終えたページに変わった時は、開いたお気に入りだけに最後に購入した日時を保存し、最後にカートインした日時とリマインドは変えない。
    /// 同じ保存先のほかのお気に入りには付けない (同じ店のカートに入っていても、アプリは開いたお気に入りしか知らないため)。
    @Test func 支払いを終えたら開いたお気に入りだけに最後に購入した日時を保存する() throws {
        let fileURL = try fileURLWithCartInFavorites()
        #expect(
            try recordFavoritePurchaseIfCheckoutCompleted(
                url: try #require(URL(string: "https://mori-coffee.example/checkouts/cn/hWN1a2/thank-you")),
                favoriteID: purchasedFavoriteID,
                now: purchasedAt,
                fileURL: fileURL
            )
        )
        let favorites = try loadFavorites(fileURL: fileURL)
        #expect(favorites.map(\.lastPurchasedAt) == [purchasedAt, nil])
        #expect(favorites.map(\.lastCartInAt) == [cartInAt, cartInAt])
        #expect(favorites.map(\.reminder?.countedFrom) == [cartInAt, cartInAt])
    }

    /// 支払いを終える前のページに変わった時は、何も保存しない (保存先のファイルの中身が変わらない)。
    @Test func 支払いを終える前のページでは何も保存しない() throws {
        let fileURL = try fileURLWithCartInFavorites()
        let savedData = try Data(contentsOf: fileURL)
        #expect(
            try !recordFavoritePurchaseIfCheckoutCompleted(
                url: try #require(URL(string: "https://mori-coffee.example/checkouts/cn/hWN1a2/payment")),
                favoriteID: purchasedFavoriteID,
                now: purchasedAt,
                fileURL: fileURL
            )
        )
        #expect(try Data(contentsOf: fileURL) == savedData)
    }

    /// 購入画面を開いている間にお気に入りが削除された時は、ほかのお気に入りに日時を付けずにエラーを投げる。
    @Test func 削除されたお気に入りでは保存せずにエラーを投げる() throws {
        let fileURL = try fileURLWithCartInFavorites()
        #expect(throws: FavoriteStoreError.favoriteNotFound) {
            try recordFavoritePurchaseIfCheckoutCompleted(
                url: try #require(URL(string: "https://mori-coffee.example/checkouts/cn/hWN1a2/thank-you")),
                favoriteID: UUID(),
                now: purchasedAt,
                fileURL: fileURL
            )
        }
        #expect(try loadFavorites(fileURL: fileURL).map(\.lastPurchasedAt) == [nil, nil])
    }

    // MARK: - 最後に購入した日の文言

    /// 東京の暦で数える。
    private var tokyoCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar
    }

    /// 最後に購入した日は、同じ年なら月と日、違う年なら年も出す (now は東京の 2026-12-01 09:00)。
    @Test(arguments: [
        ("ja", "JP", "前回の購入 11月20日", "前回の購入 2025年11月20日"),
        ("en", "US", "Last purchased Nov 20", "Last purchased Nov 20, 2025"),
    ])
    func 最後に購入した日は同じ年なら年を出さない(languageCode: String, regionCode: String, sameYearText: String, otherYearText: String) {
        let now = Date(timeIntervalSince1970: 1_796_083_200)
        #expect(lastPurchasedText(lastPurchasedAt: purchasedAt, now: now, calendar: tokyoCalendar, locale: Locale(identifier: languageCode), region: Locale.Region(regionCode)) == sameYearText)
        // 2025-11-20 00:10:00 UTC。
        #expect(
            lastPurchasedText(lastPurchasedAt: Date(timeIntervalSince1970: 1_763_597_400), now: now, calendar: tokyoCalendar, locale: Locale(identifier: languageCode), region: Locale.Region(regionCode))
                == otherYearText
        )
    }

    /// 足した 8 つの言語で、最後に購入した日の文言は日本語の前置きのまま出ない (訳が引ける)。
    @Test(arguments: ["en", "es", "fr", "de", "pt-BR", "ko", "zh-Hans", "zh-Hant"])
    func 最後に購入した日は九つの言語で訳が引ける(localeIdentifier: String) {
        let text = lastPurchasedText(lastPurchasedAt: purchasedAt, now: purchasedAt, calendar: tokyoCalendar, locale: Locale(identifier: localeIdentifier), region: nil)
        #expect(!text.contains("前回の購入"), "\(localeIdentifier): \(text)")
    }
}
