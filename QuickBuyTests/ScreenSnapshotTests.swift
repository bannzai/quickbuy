import Foundation
import SnapshotTesting
import SwiftUI
import Testing
import UIKit
@testable import QuickBuy

/// 撮る言語。snapshot テストとして起動していない時 (ほかの CI の全テストの実行等) は nil。
private let snapshotLanguage = ProcessInfo.processInfo.environment["QUICKBUY_SNAPSHOT_LANGUAGE"]

/// 画面を描いて、基準画像 (`__Snapshots__/`) と、画面が Catalog へ送る値を確かめるテスト。
///
/// 環境変数 `QUICKBUY_SNAPSHOT_LANGUAGE` の言語で起動した時だけ動く。`scripts/snapshot_testing/run-ios-snapshot-tests.sh` が言語ごとに起動する。
/// 基準画像は `.github/workflows/snapshot-testing.yml` の simulator で撮ったものだけを使う (機種と OS で描画が変わるため)。
@MainActor
@Suite(.serialized, .enabled(if: snapshotLanguage != nil))
struct ScreenSnapshotTests {
    /// 撮る画面。`rawValue` は基準画像のファイル名の先頭に使う。
    enum Screen: String, CaseIterable {
        /// トップページ。検索の結果が並んだ状態。
        case home
        /// 商品の詳細ページ。
        case productDetail
        /// 検索の結果からのお気に入りの追加。
        case catalogAddFavorite
        /// お気に入りの一覧。Shopify の店の商品と Amazon の商品が並んだ状態。
        case favorites
        /// お気に入りが 1 件も無い一覧。
        case favoritesEmpty
        /// リマインドを設定したお気に入りの編集。
        case editFavorite
        /// Amazon の商品のお気に入りの編集。
        case editAmazonFavorite
        /// 商品ページの URL からのお気に入りの追加。
        case addFavorite
        /// 商品名の無い Amazon の URL を渡した、お気に入りの追加の確認。
        case addAmazonFavorite
        /// 設定。
        case settings
        /// お問い合わせのフォーム。
        case contactForm
        /// 通知の許可の説明。
        case notificationPermissionExplanation
        /// オンボーディングの 1 ページ目 (「次へ」と「スキップ」のボタンを含む)。
        case onboardingAbout
        /// オンボーディングの使い方のページの中身。
        case onboardingHowToUse
        /// オンボーディングの向いている商品のページの中身。
        case onboardingSuitedProducts
    }

    /// 見本の店のドメイン。実在しない `.example` (RFC 2606 の予約済みのドメイン)。
    private nonisolated static let shopDomain = "mori-coffee.example"

    /// トップページの検索の応答。画像はネットワークから読むため持たせない。
    private nonisolated static let searchResponseJSON = Data(#"""
    {"jsonrpc":"2.0","id":1,"result":{"structuredContent":{"products":[
      {"id":"gid://shopify/p/1","title":"コーヒー豆 中煎り",
       "variants":[{"id":"gid://shopify/ProductVariant/1","title":"200g","price":{"amount":1800,"currency":"JPY"},"seller":{"url":"https://\#(shopDomain)"}}]},
      {"id":"gid://shopify/p/2","title":"コーヒー豆 深煎り 飲み比べセット 200g 3 種類",
       "variants":[{"id":"gid://shopify/ProductVariant/2","title":"600g","price":{"amount":4980,"currency":"JPY"},"seller":{"url":"https://long-name-roastery-and-coffee-store.example"}}]},
      {"id":"gid://shopify/p/3","title":"Organic Coffee Beans",
       "variants":[{"id":"gid://shopify/ProductVariant/3","title":"12oz","price":{"amount":2450,"currency":"JPY"},"seller":{"url":"https://beans.example"}}]},
      {"id":"gid://shopify/p/4","title":"カフェインレス コーヒー豆",
       "variants":[{"id":"gid://shopify/ProductVariant/4","title":"100g","price":{"amount":980,"currency":"JPY"},"seller":{"url":"https://decaf.example"}}]}
    ]}}}
    """#.utf8)

    /// 店の入口の応答。画像はネットワークから読むため持たせない。
    private nonisolated static let storefrontProductJSON = Data(#"""
    {"jsonrpc":"2.0","id":1,"result":{"structuredContent":{"product":{
      "id":"gid://shopify/Product/1","title":"コーヒー豆 中煎り","description":{"html":"<p>毎日飲める中煎りのコーヒー豆です</p>"},
      "options":[{"name":"内容量","values":[{"label":"200g"},{"label":"500g"}]},{"name":"挽き方","values":[{"label":"豆のまま"},{"label":"粉"}]}],
      "selected":[{"name":"内容量","label":"200g"},{"name":"挽き方","label":"豆のまま"}],
      "variants":[{"id":"gid://shopify/ProductVariant/1","title":"200g / 豆のまま","price":{"amount":1800,"currency":"JPY"},"availability":{"available":true}}]}}}}
    """#.utf8)

    /// 画面 `screen` を起動した言語で描き、基準画像と比べる。
    @Test(arguments: Screen.allCases)
    func 画面が基準画像と一致する(screen: Screen) async throws {
        let language = try launchedLanguage()
        let image = try await renderedImage(screen: screen)
        // 画面を撮れたことを run-ios-snapshot-tests.sh に伝える。テストが飛ばされた時と描画に失敗した時を、画像が一致した時と見分けるため。
        FileHandle.standardOutput.write(Data("\nSNAPSHOT_CAPTURED=\(screen.rawValue).\(language) SCREENS=\(Screen.allCases.count)\n".utf8))
        assertSnapshot(
            of: image,
            // 全部の画素を比べ、人の目で分からない色の差 (GPU の描画の揺れ) だけを許す。0.98 は swift-snapshot-testing が人の目の精度に近いとする値
            // (https://github.com/pointfreeco/swift-snapshot-testing/blob/1.19.7/Sources/SnapshotTesting/Snapshotting/UIImage.swift)
            as: .image(precision: 1, perceptualPrecision: 0.98),
            named: language,
            testName: screen.rawValue
        )
    }

    /// 起動した言語 (run-ios-snapshot-tests.sh が言語ごとに決めた地域で起動する) ごとの、Catalog へ送るはずの買い手の国・言語・通貨。
    private nonisolated static let expectedCatalogContexts = [
        "ja": ["address_country": "JP", "language": "ja", "currency": "JPY"],
        "en": ["address_country": "US", "language": "en", "currency": "USD"],
        "es": ["address_country": "ES", "language": "es", "currency": "EUR"],
        "fr": ["address_country": "FR", "language": "fr", "currency": "EUR"],
        "de": ["address_country": "DE", "language": "de", "currency": "EUR"],
        "pt-BR": ["address_country": "BR", "language": "pt-BR", "currency": "BRL"],
        "ko": ["address_country": "KR", "language": "ko", "currency": "KRW"],
        "zh-Hans": ["address_country": "CN", "language": "zh-Hans", "currency": "CNY"],
        "zh-Hant": ["address_country": "TW", "language": "zh-Hant", "currency": "TWD"],
    ]

    /// 開いた時に Catalog を呼ぶ画面。
    private nonisolated static let catalogScreens: [Screen] = [.home, .productDetail, .catalogAddFavorite]

    /// Catalog を呼ぶ画面は、端末の地域の国と通貨、アプリの表示の言語を送る。
    ///
    /// 地域が日本の時は、画面が地域を渡さなくても同じ値になる。渡し忘れと固定値は、日本以外の 8 言語の起動で見つかる。
    @Test(arguments: catalogScreens)
    func 画面からの要求は端末の地域と表示の言語の値を送る(screen: Screen) async throws {
        let language = try launchedLanguage()
        let endpointURLText = try #require(screen == .home ? shopifyGlobalCatalogEndpointURL : shopifyStorefrontCatalogEndpointURL(shopDomain: Self.shopDomain)).absoluteString
        // ほかのテストが描いた画面の要求を数えないよう、描く前に消す。
        StubURLProtocol.requestedBodiesByURLText.withLock { $0[endpointURLText] = nil }
        _ = try await renderedImage(screen: screen)

        try #require(
            try Set(ShopifyCatalogTests.requestedCatalogArguments(urlText: endpointURLText).map { $0["context"] as? [String: String] })
                == [#require(Self.expectedCatalogContexts[language])]
        )
        // 送る値が合ったことを run-ios-snapshot-tests.sh に伝える。xcodebuild の終了コードだけでは、画像の不一致と見分けられないため。
        FileHandle.standardOutput.write(Data("\nCATALOG_CONTEXT_MATCHED=\(screen.rawValue).\(language) TOTAL=\(Self.catalogScreens.count)\n".utf8))
    }

    /// テストを起動した言語を返す。`QUICKBUY_SNAPSHOT_LANGUAGE` の言語でアプリが起動していない時は失敗する。
    private func launchedLanguage() throws -> String {
        let language = try #require(snapshotLanguage)
        // 指定した言語で起動していないと、別の言語の画像を基準にしてしまう。
        try #require(Bundle.main.preferredLocalizations.first == language)
        return language
    }

    /// 画面 `screen` を、お気に入りの一時ファイルと差し替えた通信で描いた画像を返す。一時ファイルと通信の差し替えは、描き終えたら片付ける。
    private func renderedImage(screen: Screen) async throws -> UIImage {
        let favoritesFileURL = FileManager.default.temporaryDirectory.appending(path: "snapshot-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: favoritesFileURL) }
        // トップページは `URLSession.shared` で検索するため、共有の通信も差し替える。
        URLProtocol.registerClass(StubURLProtocol.self)
        defer { URLProtocol.unregisterClass(StubURLProtocol.self) }

        return try await renderedImage(rootView: view(screen: screen, favoritesFileURL: favoritesFileURL))
    }

    /// 画面 `screen` を、固定のデータを入れて返す。お気に入りは `favoritesFileURL` に保存する。
    private func view(screen: Screen, favoritesFileURL: URL) throws -> AnyView {
        switch screen {
        case .home:
            StubURLProtocol.stubResponses.withLock {
                $0[shopifyGlobalCatalogEndpointURL.absoluteString] = .http(statusCode: 200, body: Self.searchResponseJSON)
            }
            return AnyView(HomeView(favoritesFileURL: favoritesFileURL))
        case .productDetail:
            try stubStorefront()
            return AnyView(NavigationStack {
                CatalogProductDetailView(
                    searchedProduct: searchedProduct(),
                    shopDomain: Self.shopDomain,
                    searchFetchedAt: .now,
                    urlSession: StubURLProtocol.urlSession()
                ) {}
            }.tint(quickBuyAccentColor))
        case .catalogAddFavorite:
            try stubStorefront()
            return AnyView(CatalogAddFavoriteView(
                searchedProduct: searchedProduct(),
                shopDomain: Self.shopDomain,
                favoritesFileURL: favoritesFileURL,
                urlSession: StubURLProtocol.urlSession()
            ) {})
        case .favorites:
            try saveFavorites(favorites: listedFavorites(), fileURL: favoritesFileURL)
            return AnyView(favoritesListView(favoritesFileURL: favoritesFileURL))
        case .favoritesEmpty:
            return AnyView(favoritesListView(favoritesFileURL: favoritesFileURL))
        case .editFavorite:
            return AnyView(EditFavoriteView(favorite: editedFavorite(), favoritesFileURL: favoritesFileURL) {})
        case .editAmazonFavorite:
            return AnyView(EditFavoriteView(favorite: amazonFavorite(quantity: 3), favoritesFileURL: favoritesFileURL) {})
        case .addFavorite:
            return AnyView(AddFavoriteView(
                initialText: "",
                favoritesFileURL: favoritesFileURL,
                urlSession: StubURLProtocol.urlSession(),
                finishAddition: finishFavoriteAddition(choice:favorites:fileURL:)
            ) {})
        case .addAmazonFavorite:
            return AnyView(AddFavoriteView(
                initialText: "https://www.amazon.co.jp/dp/B000000000",
                favoritesFileURL: favoritesFileURL,
                urlSession: StubURLProtocol.urlSession(),
                finishAddition: finishFavoriteAddition(choice:favorites:fileURL:)
            ) {})
        case .settings:
            return AnyView(SettingsView(favoritesFileURL: favoritesFileURL, versionText: "1.0.0 (1)") {})
        case .contactForm:
            return AnyView(NavigationStack { ContactFormView() }.tint(quickBuyAccentColor))
        case .notificationPermissionExplanation:
            return try AnyView(NotificationPermissionExplanationView(userDefaults: snapshotUserDefaults()) {})
        case .onboardingAbout:
            return try AnyView(OnboardingView(userDefaults: snapshotUserDefaults()) {})
        case .onboardingHowToUse:
            return AnyView(OnboardingPageView(page: .howToUse).tint(quickBuyAccentColor))
        case .onboardingSuitedProducts:
            return AnyView(OnboardingPageView(page: .suitedProducts).tint(quickBuyAccentColor))
        }
    }

    /// お気に入りの一覧を返す。通知の許可の説明が一覧に重ならないよう、オンボーディングを出している間の扱いにする。
    private func favoritesListView(favoritesFileURL: URL) -> some View {
        FavoritesListView(
            favoritesFileURL: favoritesFileURL,
            remindersRestoredAt: nil,
            isOnboardingPresented: true,
            isPurchaseScreenPresented: false,
            purchaseScreenDismissedAt: nil
        ) { _ in }
    }

    /// 一覧に並べるお気に入り。リマインドの 3 つの状態と、最後にカートインした日・購入した日のある行を含む。
    private func listedFavorites() -> [Favorite] {
        var favorites = sampleFavorites()
        // 日数がとうに過ぎているため、いつ撮っても「そろそろ買う頃」になる。
        favorites[0].reminder = Reminder(intervalDays: 30, countedFrom: Self.pastDate)
        favorites[0].lastCartInAt = Self.pastDate
        favorites[0].lastPurchasedAt = Self.pastDate
        // 今から数え始めるため、いつ撮っても「30 日後」になる。
        favorites[1].reminder = Reminder(intervalDays: 30, countedFrom: .now)
        return favorites + [amazonFavorite(quantity: 1)]
    }

    /// 個数 `quantity` の Amazon の商品のお気に入り。
    private func amazonFavorite(quantity: Int) -> Favorite {
        Favorite(
            id: UUID(uuidString: "5A3B1EAA-AAAA-4AAA-8AAA-AAAAAAAAAAA4")!,
            name: "キッチンペーパー",
            imageURL: nil,
            quantity: quantity,
            product: .amazon(AmazonProduct(asin: "B000000000")),
            reminder: nil
        )
    }

    /// 編集の画面で開くお気に入り。
    private func editedFavorite() -> Favorite {
        var favorite = sampleFavorites()[0]
        favorite.lastCartInAt = Self.pastDate
        // 数え始めが今より後なら、次の知らせは撮った日によらず最初の回 (2100 年 1 月 31 日) になる。
        favorite.reminder = Reminder(intervalDays: 30, countedFrom: Self.futureDate)
        return favorite
    }

    /// 2025 年 1 月 1 日 12 時 (UTC)。撮る年と違うため、日付の文言は年を含む形で変わらない。
    private static let pastDate = Date(timeIntervalSince1970: 1_735_732_800)

    /// 2100 年 1 月 1 日 12 時 (UTC)。
    private static let futureDate = Date(timeIntervalSince1970: 4_102_488_000)

    /// 検索の結果で押した商品。
    private func searchedProduct() -> ShopifyCatalogProduct {
        ShopifyCatalogProduct(
            id: "gid://shopify/p/1",
            title: "コーヒー豆 中煎り",
            description: nil,
            media: nil,
            options: nil,
            selected: nil,
            variants: [
                ShopifyCatalogVariant(
                    id: "gid://shopify/ProductVariant/1",
                    title: "200g",
                    price: ShopifyCatalogMoney(amount: 1800, currency: "JPY"),
                    availability: .init(available: true),
                    seller: .init(url: "https://\(Self.shopDomain)")
                ),
            ]
        )
    }

    /// 見本の店の入口の応答を登録する。
    private func stubStorefront() throws {
        let endpointURL = try #require(shopifyStorefrontCatalogEndpointURL(shopDomain: Self.shopDomain))
        StubURLProtocol.stubResponses.withLock {
            $0[endpointURL.absoluteString] = .http(statusCode: 200, body: Self.storefrontProductJSON)
        }
    }

    /// 画面が記録を書く先。アプリの設定 (`UserDefaults.standard`) を変えないために分ける。
    private func snapshotUserDefaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "ScreenSnapshotTests"))
    }

    /// `rootView` を simulator の画面と同じ大きさのウィンドウに出し、通信の結果が反映されて描画が落ち着いた後の画像を返す。
    ///
    /// `Snapshotting.image(on:)` を使わないのは、画面に出した直後の画像を撮り、`onAppear` から始まる検索の結果が入らないため。
    private func renderedImage(rootView: AnyView) async throws -> UIImage {
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(true) }
        let window = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first.map(UIWindow.init(windowScene:)))
        // 撮るのはライトの外観だけ。simulator の外観の設定で画像が変わらないよう固定する。
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: rootView)
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        // 既定の形式 (端末の 3 倍・広色域の 16 bit) では 9 言語分の基準画像が 37 MB になり、更新のたびにリポジトリに残るため、文字を読める 2 倍・8 bit で撮る。
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.preferredRange = .standard
        // 画面全体を塗るウィンドウを撮るため透明な画素が無く、画像に透明度を持たせない。
        format.opaque = true

        var previousPNG: Data?
        // 0.5 秒おきに撮り、2 回続けて同じ画像になったら落ち着いたとみなす。0.5 秒は、差し替えた通信の応答が次の 1 枚までに画面へ出る長さとして決めた間隔。30 回 (15 秒) は、混んだ runner でも差し替えた通信と描画が終わる長さとして決めた上限。
        for _ in 0 ..< 30 {
            try await Task.sleep(for: .milliseconds(500))
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let png = try #require(image.pngData())
            if png == previousPNG {
                return image
            }
            previousPNG = png
        }
        throw SnapshotRenderingError.notSettled
    }
}

/// 画面を画像にできなかった理由。
private enum SnapshotRenderingError: Error {
    /// 上限の時間を過ぎても描画が変わり続けた。
    case notSettled
}
