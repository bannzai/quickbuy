import Foundation
import Testing
@testable import QuickBuy

/// Amazon の商品ページの URL と短い URL から ASIN を取り出す関数、商品ページの URL を組み立てる関数、Amazon のお気に入りを作る関数を確かめる。
struct AmazonProductPageTests {
    /// テストごとに別の、短い URL の英数字の部分を返す (テストどうしが同じ URL の応答を取り合わないため)。
    private func uniqueShortURLCode() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }

    // MARK: - 商品ページの URL から ASIN を取り出す

    /// 3 つの形 (`/dp/`・`/gp/product/`・`/gp/aw/d/`) と、商品名の部分・`ref=` の部分・引数・末尾の `/` が付いた形から ASIN を取り出す。小文字の ASIN は大文字にする。
    @Test(arguments: [
        ("https://www.amazon.co.jp/dp/4065356113", "4065356113"),
        ("https://www.amazon.co.jp/dp/B0DTESTAB1/", "B0DTESTAB1"),
        ("https://www.amazon.co.jp/dp/4065356113?ref_=cm_sw_r_cp_ud_dp_EXAMPLEEXAMPLEEXAMPL_1&skipTwisterOG=2", "4065356113"),
        ("https://www.amazon.co.jp/Python-CasADi/dp/4065356113/ref=sr_1_1?keywords=casadi", "4065356113"),
        ("https://www.amazon.co.jp/%E3%82%B3%E3%83%BC%E3%83%92%E3%83%BC/dp/B0DTESTAB1", "B0DTESTAB1"),
        ("https://www.amazon.co.jp/gp/product/4065356113", "4065356113"),
        ("https://www.amazon.co.jp/gp/product/4065356113/ref=ppx_yo_dt_b_asin_title", "4065356113"),
        ("https://www.amazon.co.jp/gp/aw/d/4065356113", "4065356113"),
        ("https://www.amazon.co.jp/dp/b0dtestab1", "B0DTESTAB1"),
        ("HTTPS://WWW.AMAZON.CO.JP/dp/4065356113", "4065356113"),
        ("https://www.amazon.co.jp/dp/406535611X", "406535611X"),
        ("https://www.amazon.co.jp/dp/4065356113#customerReviews", "4065356113"),
        // 表示の言語が付く形
        ("https://www.amazon.co.jp/-/en/dp/4873115655", "4873115655"),
        ("https://www.amazon.co.jp/-/en/Readable-Code/dp/4873115655/ref=sr_1_1?keywords=code", "4873115655"),
        ("https://www.amazon.co.jp/-/en/gp/product/4873115655", "4873115655"),
        ("https://www.amazon.co.jp/-/en/gp/aw/d/4873115655", "4873115655"),
        ("https://www.amazon.co.jp/-/zh_TW/dp/4873115655", "4873115655"),
    ])
    func 商品ページのURLからASINを取り出す(text: String, expectedASIN: String) {
        #expect(amazonASIN(text: text) == expectedASIN)
    }

    /// 商品ページの URL と似ているが受け取らない形では nil を返す。
    @Test(arguments: [
        // ホストが www.amazon.co.jp でない (ほかの国・www の無い形・短い URL・似たドメイン)
        "https://www.amazon.com/dp/4065356113",
        "https://amazon.co.jp/dp/4065356113",
        "https://amzn.asia/d/8TwVTO3",
        "https://www.amazon.co.jp.evil.example/dp/4065356113",
        // https でない・認証情報・ポート
        "http://www.amazon.co.jp/dp/4065356113",
        "https://user@www.amazon.co.jp/dp/4065356113",
        "https://www.amazon.co.jp:8443/dp/4065356113",
        // ASIN の形でない (9 文字・11 文字・記号)
        "https://www.amazon.co.jp/dp/406535611",
        "https://www.amazon.co.jp/dp/40653561130",
        "https://www.amazon.co.jp/dp/40653561-3",
        // 受け取らないパスの形 (商品名の部分が 2 つ・ref= で始まらない後ろの部分・後ろの部分が 2 つ・ASIN が無い・カート・検索・gp の途中まで)
        "https://www.amazon.co.jp/a/b/dp/4065356113",
        "https://www.amazon.co.jp/dp/4065356113/cart",
        "https://www.amazon.co.jp/dp/4065356113/ref=a/ref=b",
        "https://www.amazon.co.jp/dp/",
        "https://www.amazon.co.jp/gp/cart/view.html",
        "https://www.amazon.co.jp/s?k=coffee",
        "https://www.amazon.co.jp/gp/product/",
        "https://www.amazon.co.jp/gp/aw/d/",
        "https://www.amazon.co.jp//dp/4065356113",
        // 表示の言語の形でない・言語の後ろが商品ページの形でない (言語が無い・3 文字・数字・言語が 2 回・商品名の部分が 2 つ・カート・ASIN が無い)
        "https://www.amazon.co.jp/-//dp/4873115655",
        "https://www.amazon.co.jp/-/eng/dp/4873115655",
        "https://www.amazon.co.jp/-/e1/dp/4873115655",
        "https://www.amazon.co.jp/-/en/-/en/dp/4873115655",
        "https://www.amazon.co.jp/-/en/a/b/dp/4873115655",
        "https://www.amazon.co.jp/-/en/gp/cart/view.html",
        "https://www.amazon.co.jp/-/en/dp/",
        "https://www.amazon.co.jp/-/en",
        // 印字できる ASCII 以外を含む
        "https://www.amazon.co.jp/dp/4065356113 ",
        "https://www.amazon.co.jp/コーヒー/dp/4065356113",
        "",
    ])
    func 受け取らない形ではASINを返さない(text: String) {
        #expect(amazonASIN(text: text) == nil)
    }

    // MARK: - 短い URL

    /// `https://amzn.asia/d/{英数字}` の形は URL を返す (ホストの大文字は小文字にそろえる)。
    @Test(arguments: [
        ("https://amzn.asia/d/8TwVTO3", "https://amzn.asia/d/8TwVTO3"),
        ("https://AMZN.ASIA/d/8TwVTO3", "https://amzn.asia/d/8TwVTO3"),
    ])
    func 短いURLの形はURLを返す(text: String, expectedURLText: String) {
        #expect(amazonShortURL(text: text)?.absoluteString == expectedURLText)
    }

    /// 短い URL と似ているが受け取らない形では nil を返す。
    @Test(arguments: [
        "https://amzn.to/3abcDEF",
        "https://a.co/d/8TwVTO3",
        "http://amzn.asia/d/8TwVTO3",
        "https://amzn.asia/d/8TwVTO3?tag=x",
        "https://amzn.asia/d/",
        "https://amzn.asia/d/8Tw-VTO3",
        "https://amzn.asia/d/8TwVTO3/x",
        "https://amzn.asia/x/8TwVTO3",
        "https://user@amzn.asia/d/8TwVTO3",
        "https://amzn.asia:8443/d/8TwVTO3",
    ])
    func 受け取らない短いURLの形ではnilを返す(text: String) {
        #expect(amazonShortURL(text: text) == nil)
    }

    // MARK: - 商品ページの URL を組み立てる

    /// ASIN から、運営者のアソシエイトの ID (`tag`) だけを引数に付けた商品ページの URL を組み立てる。
    @Test func ASINから商品ページのURLを組み立てる() throws {
        let url = try #require(amazonProductPageURL(asin: "B0DTESTAB1"))
        #expect(url.absoluteString == "https://www.amazon.co.jp/dp/B0DTESTAB1?tag=affiliategene-22")
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [URLQueryItem(name: "tag", value: "affiliategene-22")])
    }

    /// 登録の時に渡された URL (商品ページの URL と、短い URL の転送先) に他人のアソシエイトの ID が付いていても、保存するファイルと開く URL に入らない。
    @Test(arguments: [true, false])
    func 渡されたURLのアソシエイトのIDは保存も使用もしない(isShortURL: Bool) async throws {
        let productPageURLText = "https://www.amazon.co.jp/dp/B0DTESTAB4?tag=someoneelse-22&linkCode=ll1&ascsubtag=someonesub"
        let shortURLText = "https://amzn.asia/d/\(uniqueShortURLCode())"
        StubURLProtocol.stubResponses.withLock { $0[shortURLText] = .redirect(locationURLText: productPageURLText) }
        let additionProduct = try await loadFavoriteAdditionProduct(text: isShortURL ? shortURLText : productPageURLText, urlSession: StubURLProtocol.urlSession())
        guard case let .amazon(asin) = additionProduct else {
            Issue.record("Amazon の商品として返らなかった: \(additionProduct)")
            return
        }
        let fileURL = FileManager.default.temporaryDirectory.appending(path: "favorites-\(UUID().uuidString).json")
        try finishFavoriteAddition(choice: .add, favorites: [amazonFavorite(asin: asin, name: "単3電池", id: UUID())], fileURL: fileURL)

        let savedText = try String(contentsOf: fileURL, encoding: .utf8)
        #expect(savedText.contains("B0DTESTAB4"))
        #expect(!savedText.contains("someone"))
        #expect(!savedText.contains("tag"))
        #expect(try loadFavorites(fileURL: fileURL).map { openingURL(favorite: $0)?.absoluteString } == ["https://www.amazon.co.jp/dp/B0DTESTAB4?tag=affiliategene-22"])
    }

    /// ASIN の形でない値 (空・9 文字・11 文字・小文字・パスや引数を含む) では組み立てない。
    @Test(arguments: ["", "B0DTESTAB", "B0DTESTAB12", "b0dtestab1", "B0DTE/../X", "B0DTEST?a="])
    func ASINの形でない値では組み立てない(asin: String) {
        #expect(amazonProductPageURL(asin: asin) == nil)
    }

    // MARK: - 渡された文字列から ASIN を読む

    /// 商品ページの URL は通信せずに ASIN を返す。前に文章が付いた共有の文字列 (改行区切り) からも読む。
    @Test(arguments: [
        "  https://www.amazon.co.jp/dp/4065356113\n",
        "PythonとCasADiで学ぶモデル予測制御\nhttps://www.amazon.co.jp/dp/4065356113?ref_=cm_sw_r_cp_ud_dp",
    ])
    func 商品ページのURLは通信せずにASINを返す(text: String) async throws {
        let requestedCountBefore = StubURLProtocol.requestedURLTexts.withLock { $0.filter { $0.contains("amazon") }.count }
        #expect(try await loadAmazonASIN(text: text, urlSession: StubURLProtocol.urlSession()) == "4065356113")
        #expect(StubURLProtocol.requestedURLTexts.withLock { $0.filter { $0.contains("amazon") }.count } == requestedCountBefore)
    }

    /// 短い URL は、短い URL だけに GET し、転送先の商品ページを取得せずに転送先の URL から ASIN を返す。
    @Test func 短いURLは転送先からASINを返し転送先を取得しない() async throws {
        let shortURLText = "https://amzn.asia/d/\(uniqueShortURLCode())"
        let redirectedURLText = "https://www.amazon.co.jp/dp/B0DTESTAB2?ref_=cm_sw_r_cp_ud_dp_\(uniqueShortURLCode())"
        StubURLProtocol.stubResponses.withLock { $0[shortURLText] = .redirect(locationURLText: redirectedURLText) }

        #expect(try await loadAmazonASIN(text: "おすすめ \(shortURLText)", urlSession: StubURLProtocol.urlSession()) == "B0DTESTAB2")
        #expect(StubURLProtocol.requestedURLTexts.withLock { $0.filter { $0 == shortURLText }.count } == 1)
        #expect(StubURLProtocol.requestedURLTexts.withLock { !$0.contains(redirectedURLText) })
    }

    /// 短い URL の転送先が www.amazon.co.jp の商品ページでない時は「受け取らない Amazon の URL」で終わり、転送先を取得しない。
    @Test(arguments: ["https://www.amazon.com/dp/B0DTESTAB2", "https://evil.example/dp/B0DTESTAB2", "https://www.amazon.co.jp/s?k=coffee"])
    func 短いURLの転送先が商品ページでなければ断る(redirectedURLText: String) async {
        let shortURLText = "https://amzn.asia/d/\(uniqueShortURLCode())"
        StubURLProtocol.stubResponses.withLock { $0[shortURLText] = .redirect(locationURLText: redirectedURLText) }

        await #expect(throws: FavoriteAdditionLoadError.notAmazonProductPageURL) {
            try await loadAmazonASIN(text: shortURLText, urlSession: StubURLProtocol.urlSession())
        }
        #expect(StubURLProtocol.requestedURLTexts.withLock { !$0.contains(redirectedURLText) })
    }

    /// 短い URL への通信に失敗した時と、転送しない応答 (200) が返った時は「一時的に取得できない」で終わる。
    @Test(arguments: [StubURLProtocol.StubResponse.connectionFailure, .http(statusCode: 200, body: Data("<html></html>".utf8))])
    func 短いURLで転送されなければ一時的に取得できない(stubResponse: StubURLProtocol.StubResponse) async {
        let shortURLText = "https://amzn.asia/d/\(uniqueShortURLCode())"
        StubURLProtocol.stubResponses.withLock { $0[shortURLText] = stubResponse }

        await #expect(throws: FavoriteAdditionLoadError.temporarilyUnavailable) {
            try await loadAmazonASIN(text: shortURLText, urlSession: StubURLProtocol.urlSession())
        }
    }

    /// 受け取らない形の Amazon の URL (ほかの国・カート・ほかの短い URL・Amazon が持つホストの Shopify の商品ページの形のパス) は、通信せずに「受け取らない Amazon の URL」で終わる。
    @Test(arguments: [
        "https://www.amazon.com/dp/4065356113",
        "https://www.amazon.co.jp/gp/cart/view.html",
        "https://smile.amazon.co.jp/dp/4065356113",
        "https://amzn.to/3abcDEF",
        "https://a.co/d/8TwVTO3",
        "https://amzn.asia/products/coffee-beans",
        "https://a.co/products/coffee-beans",
        "https://amzn.to/products/coffee-beans",
        "https://www.amzn.asia/products/coffee-beans",
        "https://www.amzn.to/products/coffee-beans",
        "https://www.a.co/products/coffee-beans",
        "https://smile.amazon.com/products/coffee-beans",
        "https://AMAZON.CO.JP/products/coffee-beans",
        "https://www.amazon.co.jp/products/coffee-beans",
        "https://amazon.com/products/coffee-beans",
        "https://www.amazon.de/dp/4065356113",
    ])
    func 受け取らないAmazonのURLは通信せずに断る(text: String) async {
        let requestedCountBefore = StubURLProtocol.requestedURLTexts.withLock { $0.filter { $0.contains(text) }.count }
        await #expect(throws: FavoriteAdditionLoadError.notAmazonProductPageURL) {
            try await loadAmazonASIN(text: text, urlSession: StubURLProtocol.urlSession())
        }
        #expect(StubURLProtocol.requestedURLTexts.withLock { $0.filter { $0.contains(text) }.count } == requestedCountBefore)
    }

    /// Amazon の URL を含まない文字列 (Shopify の店の URL・ホストに amazon を含むが区切りの一部でないドメイン・ホストに amazon の部分を持つ Shopify の店の商品ページの URL・URL でない文字列) では nil を返し、Shopify の店の URL として扱わせる。
    @Test(arguments: [
        "https://mori-coffee.example/products/coffee-beans",
        "https://notamazon.example/dp/4065356113",
        "https://amazonfan.example/products/x",
        // Amazon が持つドメインに似ているが、そのドメインでもサブドメインでもないホスト (`amazonOwnedHost(host:)` の境界)。
        "https://shopamazon.com/products/x",
        "https://shopamazon.co.jp/products/x",
        "https://www.amazon.co.jp.example/products/x",
        "https://shopamzn.asia/products/x",
        "https://shopamzn.to/products/x",
        "https://coffea.co/products/x",
        "https://amazon.example/products/coffee-beans",
        "https://shop.amazon.example/products/coffee-beans?variant=1",
        "コーヒー豆",
        "",
    ])
    func AmazonのURLを含まなければnilを返す(text: String) async throws {
        #expect(try await loadAmazonASIN(text: text, urlSession: StubURLProtocol.urlSession()) == nil)
    }

    // MARK: - 追加の画面の入口

    /// 商品ページの URL と短い URL は、Shopify の店の商品ではなく Amazon の商品として返す。
    @Test func AmazonのURLはAmazonの商品として確認に進む() async throws {
        let shortURLText = "https://amzn.asia/d/\(uniqueShortURLCode())"
        StubURLProtocol.stubResponses.withLock { $0[shortURLText] = .redirect(locationURLText: "https://www.amazon.co.jp/dp/B0DTESTAB3") }
        #expect(
            try await loadFavoriteAdditionProduct(text: "https://www.amazon.co.jp/dp/B0DTESTAB1", urlSession: StubURLProtocol.urlSession())
                == .amazon(asin: "B0DTESTAB1")
        )
        #expect(try await loadFavoriteAdditionProduct(text: shortURLText, urlSession: StubURLProtocol.urlSession()) == .amazon(asin: "B0DTESTAB3"))
    }

    /// Amazon が持つホストの、Shopify の商品ページの形の URL は、Shopify の商品の情報の取得に進まず、通信せずに断る。
    @Test func AmazonのホストのShopifyの形のURLは入口でも通信せずに断る() async {
        // ほかのテストの通信と区別できるよう、テストごとに別の商品のハンドルにする。
        let productHandle = "coffee-\(UUID().uuidString.lowercased())"
        await #expect(throws: FavoriteAdditionLoadError.notAmazonProductPageURL) {
            try await loadFavoriteAdditionProduct(text: "https://www.amazon.co.jp/products/\(productHandle)", urlSession: StubURLProtocol.urlSession())
        }
        #expect(StubURLProtocol.requestedURLTexts.withLock { !$0.contains { $0.contains(productHandle) } })
    }

    /// Shopify の店の商品ページの URL は、店から取得した商品と最初の個数を返す。
    @Test func ShopifyのURLは店の商品として確認に進む() async throws {
        let shopDomain = "shop-\(UUID().uuidString.lowercased()).example"
        StubURLProtocol.stubResponses.withLock {
            $0["https://\(shopDomain)/products/coffee-beans.js"] = .http(
                statusCode: 200,
                body: Data(#"{"title":"コーヒー豆","variants":[{"id":70881412,"title":"Default Title","available":true}]}"#.utf8)
            )
        }
        let additionProduct = try await loadFavoriteAdditionProduct(text: "https://\(shopDomain)/products/coffee-beans", urlSession: StubURLProtocol.urlSession())
        guard case let .shopify(productPage, product, quantitiesByVariantID) = additionProduct else {
            Issue.record("Shopify の店の商品として返らなかった: \(additionProduct)")
            return
        }
        #expect(productPage.shopDomain == shopDomain)
        #expect(product.title == "コーヒー豆")
        #expect(quantitiesByVariantID == [70881412: 1])
    }

    /// 確認の画面の Amazon の商品は、「お気に入りに追加」で入力した名前・ASIN・受け取った時の識別子のまま保存され、「やめる」では保存されない。
    @Test func 確認したAmazonの商品は追加で保存されやめるで保存されない() throws {
        let favorites = confirmedFavorites(
            loadedProduct: nil,
            loadedAmazonProduct: ("B0DTESTAB1", UUID(uuidString: "5A3B1EAA-AAAA-4AAA-8AAA-AAAAAAAAAAA2")!),
            name: "単3電池",
            quantitiesByVariantID: [:],
            favoriteIDsByVariantID: [:]
        )
        let fileURL = FileManager.default.temporaryDirectory.appending(path: "favorites-\(UUID().uuidString).json")
        try finishFavoriteAddition(choice: .cancel, favorites: favorites, fileURL: fileURL)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
        try finishFavoriteAddition(choice: .add, favorites: favorites, fileURL: fileURL)
        #expect(
            try loadFavorites(fileURL: fileURL) == [
                Favorite(
                    id: UUID(uuidString: "5A3B1EAA-AAAA-4AAA-8AAA-AAAAAAAAAAA2")!, name: "単3電池", imageURL: nil, quantity: 1,
                    product: .amazon(AmazonProduct(asin: "B0DTESTAB1")), reminder: nil
                ),
            ]
        )
    }

    /// 確認の画面の Shopify の店の商品は、選んだ商品バリアントの個数のお気に入りになる。確認の画面に進む前は、保存するお気に入りが無い。
    @Test func 確認したShopifyの商品は選んだ個数になり確認の前は空() {
        let favoriteID = UUID(uuidString: "5A3B1EAA-AAAA-4AAA-8AAA-AAAAAAAAAAA3")!
        #expect(
            confirmedFavorites(
                loadedProduct: (
                    ShopifyProductPage(shopDomain: "mori-coffee.example", localePathComponent: nil, percentEncodedProductHandle: "coffee-beans", variantID: nil),
                    ShopifyAjaxProduct(title: "コーヒー豆", featuredImage: nil, variants: [ShopifyAjaxProduct.Variant(id: 70881412, title: "Default Title", available: true)])
                ),
                loadedAmazonProduct: nil,
                name: "いつもの豆",
                quantitiesByVariantID: [70881412: 2],
                favoriteIDsByVariantID: [70881412: favoriteID]
            ) == [
                Favorite(
                    id: favoriteID, name: "いつもの豆", imageURL: nil, quantity: 2,
                    product: .shopify(ShopifyProduct(shopDomain: "mori-coffee.example", variantID: "70881412")), reminder: nil
                ),
            ]
        )
        #expect(confirmedFavorites(loadedProduct: nil, loadedAmazonProduct: nil, name: "", quantitiesByVariantID: [:], favoriteIDsByVariantID: [:]) == [])
    }

    /// 一覧の行と編集の画面の個数は、Shopify の店の商品でだけ出し、Amazon の商品では出さない。
    @Test func 個数はShopifyの商品だけに出す() {
        #expect(!showsFavoriteQuantity(favorite: amazonFavorite(asin: "B0DTESTAB1", name: "単3電池", id: UUID())))
        #expect(
            showsFavoriteQuantity(
                favorite: Favorite(
                    id: UUID(), name: "豆", imageURL: nil, quantity: 1,
                    product: .shopify(ShopifyProduct(shopDomain: "mori-coffee.example", variantID: "70881412")), reminder: nil
                )
            )
        )
    }

    // MARK: - お気に入りにする

    /// ASIN・名前・識別子だけを持ち、商品バリアントの名前・画像の URL・リマインドを持たず、個数は 1 のお気に入りを作る。
    @Test func Amazonのお気に入りはASINと名前だけを持つ() {
        let favoriteID = UUID(uuidString: "5A3B1EAA-AAAA-4AAA-8AAA-AAAAAAAAAAA1")!
        #expect(
            amazonFavorite(asin: "B0DTESTAB1", name: "単3電池", id: favoriteID)
                == Favorite(id: favoriteID, name: "単3電池", variantName: nil, imageURL: nil, quantity: 1, product: .amazon(AmazonProduct(asin: "B0DTESTAB1")), reminder: nil)
        )
    }
}
