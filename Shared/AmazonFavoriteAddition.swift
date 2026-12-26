import Foundation

/// 文字列を空白と改行で区切った部分のうち、最初の Amazon の商品ページの URL (`amazonASIN(text:)` が通すもの) か短い URL (`amazonShortURL(text:)` が通すもの) を返す。どちらも無ければ nil を返す。
///
/// Amazon のアプリの共有は、URL の前に商品の名前などの文章を付けた文字列を渡すことがあるため、文字列の全体ではなく区切った部分ごとに見る。
func amazonURLText(text: String) -> String? {
    text.split(whereSeparator: \.isWhitespace).map(String.init).first { amazonASIN(text: $0) != nil || amazonShortURL(text: $0) != nil }
}

/// Amazon が持つドメイン (`amazonOwnedHost(host:)` がそのドメインとサブドメインを Amazon のホストとみなす)。
///
/// `amazon.co.jp` は受け取る店 (`amazonHost`) のドメイン、`amazon.com` は Amazon の米国の店のドメイン。Shopify の店がこれらのドメインで商品ページを出すことは無いため、
/// `/products/…` の形でも Shopify の店として通信しない (https://github.com/bannzai/quickbuy/pull/50 のレビューの指摘)。
/// `amazonShortURLHost` は受け取る短い URL のホスト。`amzn.to` と `a.co` は Amazon のほかの国の短い URL のホスト (https://github.com/bannzai/quickbuy/issues/35 で、Amazon の共有の操作が作るリンクとして検索で見つかった値)。
private let amazonOwnedDomains = ["amazon.co.jp", "amazon.com", amazonShortURLHost, "amzn.to", "a.co"]

/// ホストが Amazon が持つホスト (`amazonOwnedDomains` のドメインかそのサブドメイン) なら true を返す。`host` は小文字で渡す。
///
/// 名前に `amazon` を含むだけのほかのドメイン (`amazon-coffee.example` 等) は false。
func amazonOwnedHost(host: String) -> Bool {
    amazonOwnedDomains.contains { host == $0 || host.hasSuffix(".\($0)") }
}

/// 文字列を空白と改行で区切った部分のどれかが、受け取らない形の Amazon の URL として断る URL なら true を返す。受け取る形かどうかは見ない (受け取る形は `amazonURLText(text:)` が見分ける)。
///
/// 断るのは、ホストが Amazon が持つホスト (`amazonOwnedHost(host:)`) の URL と、ドメインを `.` で区切った部分のどれかが `amazon` のホスト (ほかの国の Amazon 等) で
/// Shopify の店の商品ページの形 (`shopifyProductPage(text:)`) でない URL。ホストに `amazon` の部分を持つ Shopify の店 (`amazon.example/products/…`) の商品ページの URL は断らない。
func containsRejectedAmazonURL(text: String) -> Bool {
    text.split(whereSeparator: \.isWhitespace).contains { (part: Substring) -> Bool in
        guard let host = URLComponents(string: String(part))?.host?.lowercased() else {
            return false
        }
        return amazonOwnedHost(host: host) || (host.split(separator: ".").contains("amazon") && shopifyProductPage(text: String(part)) == nil)
    }
}

/// 短い URL への GET で、最初の転送先を記録して、転送には従わない delegate。
///
/// class にしているのは、`URLSessionTaskDelegate` が `NSObject` を継承した型を求めるため。
final class AmazonShortURLRedirectRecorder: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    /// 最初の転送先の URL。転送を受けていなければ nil。`lock` を取ってから読み書きする。
    private var redirectedURL: URL?
    /// `redirectedURL` の読み書きを 1 つずつにする鍵。
    private let lock = NSLock()

    /// 最初の転送先の URL を返す。転送を受けていなければ nil。
    func firstRedirectedURL() -> URL? {
        lock.withLock { redirectedURL }
    }

    /// 転送先を記録し、転送には従わない (nil を返す)。
    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        lock.withLock {
            if redirectedURL == nil {
                redirectedURL = request.url
            }
        }
        return nil
    }
}

/// 渡された文字列 (前後の空白と改行は除く) が Amazon の商品ページの URL か短い URL を含めば、その商品の ASIN を返す。Amazon の URL を含まなければ nil を返す (Shopify の店の URL として扱う)。保存はしない。
///
/// 商品ページの URL は通信せずに `amazonASIN(text:)` で読む。短い URL は、短い URL への GET を 1 回だけ行い、転送には従わずに転送先を `amazonASIN(text:)` で読む
/// (Amazon の商品ページそのものは取得しない。Amazon が持つ名前・画像・価格を読まないため)。
/// 失敗した時は `FavoriteAdditionLoadError` を投げる。受け取らない形の Amazon の URL (`containsRejectedAmazonURL(text:)` が true) は通信せずに `notAmazonProductPageURL`、
/// 短い URL の転送先が www.amazon.co.jp の商品ページでない時は `notAmazonProductPageURL`、転送を受けられなかった時 (通信の失敗・転送しない応答) は `temporarilyUnavailable`。
/// ホストに `amazon` の部分を持つ Shopify の店 (`amazon.example` 等) の商品ページの URL は、nil を返して Shopify の店の URL として扱わせる。
func loadAmazonASIN(text: String, urlSession: URLSession) async throws -> String? {
    guard let urlText = amazonURLText(text: text) else {
        if containsRejectedAmazonURL(text: text) {
            throw FavoriteAdditionLoadError.notAmazonProductPageURL
        }
        return nil
    }
    if let asin = amazonASIN(text: urlText) {
        return asin
    }
    guard let shortURL = amazonShortURL(text: urlText) else {
        return nil
    }
    let redirectRecorder = AmazonShortURLRedirectRecorder()
    // 転送に従わない時の終わり方 (転送の応答を返すか、通信の失敗か) は通信の仕組みによって違い得るため、結果は見ずに記録した転送先だけで決める。
    _ = try? await urlSession.data(from: shortURL, delegate: redirectRecorder)
    guard let redirectedURL = redirectRecorder.firstRedirectedURL() else {
        throw FavoriteAdditionLoadError.temporarilyUnavailable
    }
    guard let asin = amazonASIN(text: redirectedURL.absoluteString) else {
        throw FavoriteAdditionLoadError.notAmazonProductPageURL
    }
    return asin
}

/// Amazon の商品の追加の確認の画面で、名前の欄に最初に入れる名前を返す。空文字と空白だけの文字列は返さない。
///
/// `text` は利用者が渡した文字列 (共有メニューから渡された文章か、入力欄に入れた文字列) で、次の順で最初に取れたものを返す (owner の決定。https://github.com/bannzai/quickbuy/issues/158 )。
/// 1. URL (`http://` か `https://` で始まり、空白か改行までの部分) を除いた文字。間の空白と改行の並びは空白 1 つにする (名前を 1 行にするため)
/// 2. 渡された Amazon の商品ページの URL の商品名の部分 (`amazonProductPageURLName(text:)`)
/// 3. 決まった名前「Amazon の商品」(`locale` の言語)
///
/// 名前の元にするのは渡された文字列だけで、通信はしない (Amazon が持つ名前を取得しない。documents/research/2026-11-18/search-api-and-amazon-purchase-url.md)。
func initialAmazonFavoriteName(text: String, locale: Locale) -> String {
    let nameWords = text.split(whereSeparator: \.isWhitespace).filter { !$0.lowercased().hasPrefix("https://") && !$0.lowercased().hasPrefix("http://") }
    guard nameWords.isEmpty else {
        return nameWords.joined(separator: " ")
    }
    return amazonURLText(text: text).flatMap(amazonProductPageURLName(text:)) ?? String(localized: LocalizedStringResource("Amazon の商品", locale: locale))
}

/// 確認の画面で利用者が名前と個数を確かめた Amazon の商品を、保存するお気に入りにして返す。保存はしない。
///
/// 持つのは ASIN・名前・個数・識別子だけで、画像の URL と商品バリアントの名前は持たない (Amazon が返す名前・画像を保存しない。documents/research/2026-11-18/search-api-and-amazon-purchase-url.md)。
func amazonFavorite(asin: String, name: String, quantity: Int, id: UUID) -> Favorite {
    Favorite(id: id, name: name, variantName: nil, imageURL: nil, quantity: quantity, product: .amazon(AmazonProduct(asin: asin)), reminder: nil)
}

/// 渡された文字列から取得した、確認の画面に出す商品。
enum FavoriteAdditionProduct: Equatable {
    /// Amazon の商品。
    case amazon(asin: String)
    /// Shopify の店の商品と、最初に選んである商品バリアントの ID ごとの個数 (`loadFavoriteAddition(text:urlSession:)` が返す値)。
    case shopify(productPage: ShopifyProductPage, product: ShopifyAjaxProduct, quantitiesByVariantID: [UInt64: Int])
}

/// 渡された文字列から、確認の画面に出す商品を取得して返す。保存はしない。
///
/// Amazon の URL を含む文字列では `loadAmazonASIN(text:urlSession:)` の結果だけで決め、Shopify の店としては通信しない。含まない文字列では `loadFavoriteAddition(text:urlSession:)` の結果を返す。
/// 失敗した時は、この 2 つの関数が投げる `FavoriteAdditionLoadError` をそのまま投げる。
func loadFavoriteAdditionProduct(text: String, urlSession: URLSession) async throws -> FavoriteAdditionProduct {
    if let asin = try await loadAmazonASIN(text: text, urlSession: urlSession) {
        return .amazon(asin: asin)
    }
    let favoriteAddition = try await loadFavoriteAddition(text: text, urlSession: urlSession)
    return .shopify(
        productPage: favoriteAddition.productPage,
        product: favoriteAddition.product,
        quantitiesByVariantID: favoriteAddition.quantitiesByVariantID
    )
}

/// 商品ページの URL からの追加の確認の画面 (`AddFavoriteView`) に出している商品と、利用者が決めた名前・個数。初めの値は、URL を受け取る前の、どの店の商品も持たない状態。
struct FavoriteAdditionConfirmation {
    /// Shopify の店の商品 (商品ページの URL から取り出した値と、店から取得した商品の JSON)。URL を受け取る前と、Amazon の商品の時は nil。
    var loadedProduct: (productPage: ShopifyProductPage, product: ShopifyAjaxProduct)?
    /// Amazon の商品の ASIN・選んでいる個数と、お気に入りにする時の識別子 (ASIN を受け取った時に 1 回だけ作り、保存まで変えない)。URL を受け取る前と、Shopify の店の商品の時は nil。
    var loadedAmazonProduct: (asin: String, quantity: Int, favoriteID: UUID)?
    /// 名前の欄の文字列。URL を受け取る前は、名前の欄を出さないため空文字。
    var name = ""
    /// 選んである商品バリアントの、商品バリアントの ID ごとの個数。選んでいない商品バリアントは入らない。Amazon の商品の時は空。
    var quantitiesByVariantID: [UInt64: Int] = [:]
    /// 商品バリアントをお気に入りにする時の識別子。商品の情報を取得した時に 1 回だけ作り、保存まで変えない。Amazon の商品の時は空。
    var favoriteIDsByVariantID: [UInt64: UUID] = [:]
    /// 商品の情報を取得した時に保存済みだったお気に入り。選んだ種類の個数を保存済みの個数から始めるために読む。読めなかった時と、Amazon の商品の時は空。
    var savedFavorites: [Favorite] = []
}

/// 渡された文字列から商品を取得し (`loadFavoriteAdditionProduct(text:urlSession:)`)、確認の画面を開いた時の状態にして返す。保存はしない。
///
/// Amazon の商品の名前は `initialAmazonFavoriteName(text:locale:)` (Amazon のページから名前を読み取らない)、個数は `initialFavoriteQuantity`。
/// Shopify の店の商品の名前は店の商品の名前、個数は最初に選んである商品バリアントだけが持ち、`favoritesFileURL` に同じ店・同じ種類のお気に入りが保存済みならその個数にする。
/// 失敗した時は、`loadFavoriteAdditionProduct(text:urlSession:)` が投げる `FavoriteAdditionLoadError` をそのまま投げる。
func loadFavoriteAdditionConfirmation(text: String, urlSession: URLSession, favoritesFileURL: URL, locale: Locale) async throws -> FavoriteAdditionConfirmation {
    switch try await loadFavoriteAdditionProduct(text: text, urlSession: urlSession) {
    case let .amazon(asin):
        return FavoriteAdditionConfirmation(
            loadedAmazonProduct: (asin, initialFavoriteQuantity, UUID()),
            name: initialAmazonFavoriteName(text: text, locale: locale)
        )
    case let .shopify(productPage, product, initialQuantitiesByVariantID):
        let savedFavorites = favoriteAdditionSavedFavorites(fileURL: favoritesFileURL)
        return FavoriteAdditionConfirmation(
            loadedProduct: (productPage, product),
            name: product.title,
            quantitiesByVariantID: variantQuantitiesStartingFromSaved(
                quantitiesByVariantID: initialQuantitiesByVariantID,
                selectedVariantIDs: Array(initialQuantitiesByVariantID.keys),
                shopDomain: productPage.shopDomain,
                savedFavorites: savedFavorites
            ),
            favoriteIDsByVariantID: makeFavoriteIDsByVariantID(product: product, makeID: { UUID() }),
            savedFavorites: savedFavorites
        )
    }
}

/// 確認の画面で利用者が確かめた商品を、保存するお気に入りにして返す。保存はしない。
///
/// Shopify の店の商品なら選んだ商品バリアントごとのお気に入り (`selectedVariantFavorites`)、Amazon の商品ならそのお気に入り 1 件 (`amazonFavorite(asin:name:quantity:id:)`)。
/// どちらも無い時 (確認の画面に進む前) は空の配列。
func confirmedFavorites(confirmation: FavoriteAdditionConfirmation) -> [Favorite] {
    if let loadedProduct = confirmation.loadedProduct {
        return selectedVariantFavorites(
            productPage: loadedProduct.productPage,
            product: loadedProduct.product,
            name: confirmation.name,
            quantitiesByVariantID: confirmation.quantitiesByVariantID,
            favoriteIDsByVariantID: confirmation.favoriteIDsByVariantID
        )
    }
    if let loadedAmazonProduct = confirmation.loadedAmazonProduct {
        return [amazonFavorite(asin: loadedAmazonProduct.asin, name: confirmation.name, quantity: loadedAmazonProduct.quantity, id: loadedAmazonProduct.favoriteID)]
    }
    return []
}
