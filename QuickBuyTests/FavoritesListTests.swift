import SwiftUI
import Testing
@testable import QuickBuy

/// お気に入りの一覧の並べ替えの位置の計算・店のドメインの表示・開発者メニューの操作を確かめる。
struct FavoritesListTests {
    /// テストごとに別の、まだ存在しない保存先のファイルの URL を返す。
    private func temporaryFavoritesFileURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "favorites-\(UUID().uuidString).json")
    }

    /// 名前だけを指定した Shopify の商品のお気に入りを返す。
    private func favorite(name: String) -> Favorite {
        Favorite(
            id: UUID(),
            name: name,
            imageURL: nil,
            quantity: 1,
            product: .shopify(ShopifyProduct(shopDomain: "mori-coffee.example", variantID: "70881412")),
            reminder: nil
        )
    }

    // MARK: - 並べ替え

    /// 「洗剤」「電池」「水」の並びで、一覧のドラッグが渡す (元の位置, 差し込む位置) ごとに、保存される並びが画面で見た並びと同じになる。
    /// 差し込む位置は、移動する前の並びで「この位置の前に入れる」(3 は末尾の後ろ)。
    @Test(arguments: [
        (0, 2, ["電池", "洗剤", "水"]),
        (0, 3, ["電池", "水", "洗剤"]),
        (2, 0, ["水", "洗剤", "電池"]),
        (2, 1, ["洗剤", "水", "電池"]),
        (1, 0, ["電池", "洗剤", "水"]),
        (1, 3, ["洗剤", "水", "電池"]),
        (1, 1, ["洗剤", "電池", "水"]),
        (1, 2, ["洗剤", "電池", "水"]),
    ])
    func ドラッグの位置から保存される並びが決まる(sourceIndex: Int, destinationOffset: Int, expectedNames: [String]) throws {
        let fileURL = temporaryFavoritesFileURL()
        let favorites = [favorite(name: "洗剤"), favorite(name: "電池"), favorite(name: "水")]
        try saveFavorites(favorites: favorites, fileURL: fileURL)
        try moveFavorite(
            id: favorites[sourceIndex].id,
            destinationIndex: destinationIndexAfterMove(sourceIndex: sourceIndex, destinationOffset: destinationOffset),
            fileURL: fileURL
        )
        #expect(try loadFavorites(fileURL: fileURL).map(\.name) == expectedNames)
    }

    // MARK: - 削除

    /// 「洗剤」「電池」「水」「米」の並びで、一覧の削除が渡す位置 (1 つ・離れた 2 つ・隣り合う 2 つ・なし) のお気に入りだけが消え、残りの並びは変わらない。
    @Test(arguments: [
        ([1], ["洗剤", "水", "米"]),
        ([0, 2], ["電池", "米"]),
        ([2, 3], ["洗剤", "電池"]),
        ([0, 1, 2, 3], []),
        ([], ["洗剤", "電池", "水", "米"]),
    ] as [([Int], [String])])
    func 渡された位置のお気に入りだけを消す(deletedIndexes: [Int], expectedNames: [String]) throws {
        let fileURL = temporaryFavoritesFileURL()
        let favorites = [favorite(name: "洗剤"), favorite(name: "電池"), favorite(name: "水"), favorite(name: "米")]
        try saveFavorites(favorites: favorites, fileURL: fileURL)
        try deleteFavorites(indexes: IndexSet(deletedIndexes), favorites: favorites, fileURL: fileURL)
        #expect(try loadFavorites(fileURL: fileURL).map(\.name) == expectedNames)
    }

    // MARK: - 「カートイン」の確認

    /// 「カートイン」を押した時刻。2026-11-18 00:00:00 UTC。
    private let pressedAt = Date(timeIntervalSince1970: 1_794_960_000)

    /// 名前・商品バリアントの名前・個数・商品・リマインドを指定したお気に入りを返す。
    private func favorite(name: String, variantName: String?, quantity: Int, product: Favorite.Product, reminder: Reminder?) -> Favorite {
        Favorite(id: UUID(), name: name, variantName: variantName, imageURL: nil, quantity: quantity, product: product, reminder: reminder)
    }

    /// 同じ商品の商品バリアント違いの 2 行と別の商品の 1 行で、「カートイン」を押した行のお気に入りを確認が指す。
    /// 先頭・途中・末尾のどの行でも、確認が持つ識別子の行のお気に入りを指す (別の行を押すと確認が持つ識別子がその行のものに替わるので、その行を指す)。
    @Test(arguments: [0, 1, 2])
    func 確認はカートインを押した行のお気に入りを指す(pressedIndex: Int) {
        let favorites = [
            favorite(
                name: "コーヒー豆 中煎り",
                variantName: "200g / 豆のまま",
                quantity: 2,
                product: .shopify(ShopifyProduct(shopDomain: "mori-coffee.example", variantID: "70881412")),
                reminder: nil
            ),
            favorite(
                name: "コーヒー豆 中煎り",
                variantName: "500g / 中挽き",
                quantity: 1,
                product: .shopify(ShopifyProduct(shopDomain: "mori-coffee.example", variantID: "70881413")),
                reminder: nil
            ),
            favorite(
                name: "洗濯用せっけん",
                variantName: nil,
                quantity: 1,
                product: .shopify(ShopifyProduct(shopDomain: "sukoyaka-soap.example", variantID: "70881382")),
                reminder: nil
            ),
        ]
        #expect(
            cartInConfirmationFavorite(confirmation: (favoriteID: favorites[pressedIndex].id, shownAt: pressedAt), favorites: favorites, now: pressedAt)
                == favorites[pressedIndex]
        )
    }

    /// 確認を出していない時・確認が指すお気に入りが一覧から消えた時・お気に入りが 1 件も無い時は、確認が指すお気に入りは無い (先頭のお気に入りなど別のものを指さない)。
    @Test func 確認を出していない時と指すお気に入りが消えた時は確認を出さない() {
        let savedFavorite = favorite(name: "コーヒー豆")
        #expect(cartInConfirmationFavorite(confirmation: nil, favorites: [savedFavorite], now: pressedAt) == nil)
        #expect(cartInConfirmationFavorite(confirmation: (favoriteID: UUID(), shownAt: pressedAt), favorites: [savedFavorite], now: pressedAt) == nil)
        #expect(cartInConfirmationFavorite(confirmation: (favoriteID: savedFavorite.id, shownAt: pressedAt), favorites: [], now: pressedAt) == nil)
    }

    /// 確認は押した時刻から 8 秒未満の間だけ出て、8 秒ちょうどからは出ない。
    @Test(arguments: [
        (elapsedSeconds: 0.0, isShown: true),
        (elapsedSeconds: 7.999, isShown: true),
        (elapsedSeconds: 8.0, isShown: false),
        (elapsedSeconds: 60.0, isShown: false),
    ])
    func 確認は押してから8秒で消える(elapsedSeconds: Double, isShown: Bool) {
        let savedFavorite = favorite(name: "コーヒー豆")
        #expect(
            (cartInConfirmationFavorite(
                confirmation: (favoriteID: savedFavorite.id, shownAt: pressedAt),
                favorites: [savedFavorite],
                now: pressedAt.addingTimeInterval(elapsedSeconds)
            ) != nil) == isShown
        )
    }

    /// 開く URL を組み立てられないお気に入り (ASIN の形でない Amazon の商品・店のドメインがホスト名の形でないもの) は、識別子が合っていても確認が指さない。
    @Test(arguments: [
        Favorite.Product.amazon(AmazonProduct(asin: "B00EXAMPL")),
        Favorite.Product.shopify(ShopifyProduct(shopDomain: "mori-coffee.example/evil", variantID: "70881412")),
    ])
    func 購入画面を開けないお気に入りには確認を出さない(product: Favorite.Product) {
        let unopenableFavorite = favorite(name: "電池", variantName: nil, quantity: 1, product: product, reminder: nil)
        #expect(cartInConfirmationFavorite(confirmation: (favoriteID: unopenableFavorite.id, shownAt: pressedAt), favorites: [unopenableFavorite], now: pressedAt) == nil)
    }

    /// 確認の 2 行目は、名前・商品バリアントの名前 (持つお気に入りだけ)・個数からなる。
    @Test func 確認の文は何を何個カートに入れて開くかを書く() {
        #expect(
            cartInConfirmationText(
                favorite: favorite(
                    name: "コーヒー豆 中煎り",
                    variantName: "200g / 豆のまま",
                    quantity: 2,
                    product: .shopify(ShopifyProduct(shopDomain: "mori-coffee.example", variantID: "70881412")),
                    reminder: nil
                ), locale: Locale(identifier: "ja")
            ) == "コーヒー豆 中煎り 200g / 豆のまま を 2 個カートに入れて開きます"
        )
        #expect(
            cartInConfirmationText(
                favorite: favorite(
                    name: "洗濯用せっけん",
                    variantName: nil,
                    quantity: 12,
                    product: .shopify(ShopifyProduct(shopDomain: "sukoyaka-soap.example", variantID: "70881382")),
                    reminder: nil
                ), locale: Locale(identifier: "ja")
            ) == "洗濯用せっけん を 12 個カートに入れて開きます"
        )
    }

    /// Amazon の商品の確認は、何を何個カートに入れる Amazon の画面を開くかを書く。確認は Amazon の商品も指す。
    @Test func Amazonの商品の確認は何を何個カートに入れる画面を開くかを書く() {
        let amazonFavorite = favorite(name: "単3電池", variantName: nil, quantity: 2, product: .amazon(AmazonProduct(asin: "B0DTESTAB1")), reminder: nil)
        #expect(cartInConfirmationText(favorite: amazonFavorite, locale: Locale(identifier: "ja")) == "単3電池 を 2 個カートに入れる Amazon の画面を開きます")
        #expect(cartInConfirmationFavorite(confirmation: (favoriteID: amazonFavorite.id, shownAt: pressedAt), favorites: [amazonFavorite], now: pressedAt) == amazonFavorite)
    }

    /// 確認の「開く」で、確認が指すお気に入りの店のドメイン・商品バリアントの ID・保存済みの個数 (確認を出した後に変えた個数を含む) から組み立てた URL が返り、
    /// そのお気に入りのリマインドだけが開いた時刻から数え直され、そのお気に入りだけが最後にカートインした日時を持つ。
    @Test func 開くは確認を出した後に変えた個数で確認が指すお気に入りのURLを返す() throws {
        let fileURL = temporaryFavoritesFileURL()
        // 2026-11-17 00:00:00 UTC。
        let countedFrom = Date(timeIntervalSince1970: 1_794_873_600)
        let pressedFavorite = favorite(
            name: "コーヒー豆 中煎り",
            variantName: "500g / 中挽き",
            quantity: 1,
            product: .shopify(ShopifyProduct(shopDomain: "mori-coffee.example", variantID: "70881413")),
            reminder: Reminder(intervalDays: 7, countedFrom: countedFrom)
        )
        try saveFavorites(
            favorites: [
                favorite(
                    name: "コーヒー豆 中煎り",
                    variantName: "200g / 豆のまま",
                    quantity: 2,
                    product: .shopify(ShopifyProduct(shopDomain: "mori-coffee.example", variantID: "70881412")),
                    reminder: Reminder(intervalDays: 30, countedFrom: countedFrom)
                ),
                pressedFavorite,
            ],
            fileURL: fileURL
        )

        // 数え始めてから 10 日後 (10 × 86400 秒)。
        let openedAt = countedFrom.addingTimeInterval(864_000)
        try updateFavorite(id: pressedFavorite.id, name: pressedFavorite.name, quantity: 3, fileURL: fileURL)
        #expect(
            try openingURL(
                favoriteID: try #require(
                    cartInConfirmationFavorite(
                        confirmation: (favoriteID: pressedFavorite.id, shownAt: openedAt),
                        favorites: try loadFavorites(fileURL: fileURL),
                        now: openedAt
                    )
                ).id,
                now: openedAt,
                fileURL: fileURL
            )?.absoluteString
                == "https://mori-coffee.example/cart/add?id=70881413&quantity=3"
        )
        #expect(try loadFavorites(fileURL: fileURL).map(\.reminder) == [
            Reminder(intervalDays: 30, countedFrom: countedFrom),
            Reminder(intervalDays: 7, countedFrom: openedAt),
        ])
        // 「開く」を押したお気に入りだけが、最後にカートインした日時を持つ。確認を出していない行は変えない。
        #expect(try loadFavorites(fileURL: fileURL).map(\.lastCartInAt) == [nil, openedAt])
    }

    // MARK: - 店のドメインの表示

    /// Shopify の商品は保存した店のドメイン、Amazon の商品は追加の確認の画面と同じ `www.amazon.co.jp` を表示する。
    @Test func 店のドメインを表示の文字列にする() {
        #expect(shopDomainText(favorite: favorite(name: "コーヒー豆")) == "mori-coffee.example")
        #expect(
            shopDomainText(
                favorite: Favorite(id: UUID(), name: "電池", imageURL: nil, quantity: 1, product: .amazon(AmazonProduct(asin: "B00EXAMPLE")), reminder: nil)
            ) == "www.amazon.co.jp"
        )
    }

    // MARK: - 開発者メニュー

    /// 見本は 3 件で、どれも購入画面の URL を組み立てられ、店のドメインは実在しない `.example`。商品バリアントの名前を持つものと持たないものがある。
    @Test func 見本のお気に入りは購入画面を開ける形で実在しない店を指す() {
        #expect(sampleFavorites().map(\.name) == ["コーヒー豆", "洗濯用せっけん", "プロテイン"])
        #expect(sampleFavorites().map(\.variantName) == ["200g / 豆のまま", nil, "1kg"])
        #expect(
            sampleFavorites().map { openingURL(favorite: $0)?.absoluteString } == [
                "https://mori-coffee.example/cart/add?id=70881412&quantity=2",
                "https://sukoyaka-soap.example/cart/add?id=70881382&quantity=1",
                "https://karada-store.example/cart/add?id=70881999&quantity=1",
            ]
        )
    }

    /// 開発者メニューの見本の商品は、ネットワークに出ない通信で、実在しない店の 3 つの商品バリアントを持つ商品として読める。
    @Test func 見本の商品は追加の画面に3つの商品バリアントを未選択で出す() async throws {
        let favoriteAddition = try await loadFavoriteAddition(text: sampleProductPageURLText, urlSession: sampleProductURLSession())
        #expect(favoriteAddition.productPage.shopDomain == "mori-coffee.example")
        #expect(favoriteAddition.product.title == "コーヒー豆 中煎り")
        #expect(favoriteAddition.product.variants.map(\.title) == ["200g / 豆のまま", "500g / 中挽き", "1kg / 豆のまま"])
        #expect(favoriteAddition.quantitiesByVariantID == [:])
    }

    /// 見本を入れると、保存済みのお気に入りの後ろに 3 件が足される。もう一度入れても増えず、利用者が変えた見本の名前も戻らない。
    @Test func 見本を入れると末尾に足され2回目は増えない() throws {
        let fileURL = temporaryFavoritesFileURL()
        let existingFavorite = favorite(name: "自分で入れた商品")
        try saveFavorites(favorites: [existingFavorite], fileURL: fileURL)
        try insertSampleFavorites(fileURL: fileURL)
        #expect(try loadFavorites(fileURL: fileURL) == [existingFavorite] + sampleFavorites())
        try updateFavorite(id: sampleFavorites()[0].id, name: "名前を変えた見本", quantity: 4, fileURL: fileURL)
        try insertSampleFavorites(fileURL: fileURL)
        #expect(try loadFavorites(fileURL: fileURL).map(\.name) == ["自分で入れた商品", "名前を変えた見本", "洗濯用せっけん", "プロテイン"])
    }

    /// 見本を消すと、名前を変えた見本を含む見本の 3 件だけが無くなり、自分で入れたお気に入りは並びも値もそのまま残る。もう一度消しても変わらない。
    @Test func 見本を消すと自分で入れたお気に入りだけが残る() throws {
        let fileURL = temporaryFavoritesFileURL()
        let firstOwnFavorite = favorite(name: "自分で入れた商品")
        let secondOwnFavorite = favorite(name: "後から入れた商品")
        try saveFavorites(favorites: [firstOwnFavorite], fileURL: fileURL)
        try insertSampleFavorites(fileURL: fileURL)
        try addFavorite(favorite: secondOwnFavorite, fileURL: fileURL)
        try updateFavorite(id: sampleFavorites()[1].id, name: "名前を変えた見本", quantity: 4, fileURL: fileURL)
        try deleteSampleFavorites(fileURL: fileURL)
        #expect(try loadFavorites(fileURL: fileURL) == [firstOwnFavorite, secondOwnFavorite])
        try deleteSampleFavorites(fileURL: fileURL)
        #expect(try loadFavorites(fileURL: fileURL) == [firstOwnFavorite, secondOwnFavorite])
    }

    /// 見本と同じ店・同じ種類を自分で入れていても、見本の出し入れは自分の行の個数を書き換えない (見本は別の行として足され、消すとその行だけが無くなる)。
    @Test func 見本と同じ商品の自分の行は見本の出し入れで変わらない() throws {
        let fileURL = temporaryFavoritesFileURL()
        let ownFavorite = Favorite(id: UUID(), name: "自分で入れた商品", imageURL: nil, quantity: 1, product: sampleFavorites()[0].product, reminder: nil)
        try saveFavorites(favorites: [ownFavorite], fileURL: fileURL)
        try insertSampleFavorites(fileURL: fileURL)
        #expect(try loadFavorites(fileURL: fileURL) == [ownFavorite] + sampleFavorites())
        try deleteSampleFavorites(fileURL: fileURL)
        #expect(try loadFavorites(fileURL: fileURL) == [ownFavorite])
    }

    /// 見本だけが入っている時に消すと 0 件になり、保存先のファイルが無い時に消しても 0 件のまま。
    @Test func 見本だけの時に消すと0件になる() throws {
        let fileURL = temporaryFavoritesFileURL()
        try deleteSampleFavorites(fileURL: fileURL)
        #expect(try loadFavorites(fileURL: fileURL) == [])
        try insertSampleFavorites(fileURL: fileURL)
        try deleteSampleFavorites(fileURL: fileURL)
        #expect(try loadFavorites(fileURL: fileURL) == [])
    }

    // MARK: - 説明文の背景

    /// お気に入りがある一覧で、下の説明文の背景の画素が、その下の画面の背景の画素と同じ値になる (ライトモードとダークモード)。
    @MainActor
    @Test(arguments: [UIUserInterfaceStyle.light, .dark])
    func 説明文の背景は下の画面の背景と同じ色になる(style: UIUserInterfaceStyle) async throws {
        let fileURL = temporaryFavoritesFileURL()
        try saveFavorites(favorites: [favorite(name: "洗剤")], fileURL: fileURL)
        let window = try UIWindow(windowScene: #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.overrideUserInterfaceStyle = style
        // オンボーディングを出している間として渡し、通知の許可の説明の画面が一覧の上に出ないようにする。
        window.rootViewController = UIHostingController(rootView: FavoritesListView(
            favoritesFileURL: fileURL,
            remindersRestoredAt: nil,
            isOnboardingPresented: true,
            isPurchaseScreenPresented: false,
            purchaseScreenDismissedAt: nil
        ) { _ in })
        window.isHidden = false
        defer { window.isHidden = true }

        let footerFrame = try #require(await descriptionFooterFrame(window: window))
        let image = try #require(UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }.cgImage)
        let scale = CGFloat(image.width) / window.bounds.width
        // x は、説明文の文字も行のカードも左の端から 16 pt 以上内側にあるため、どちらにも当たらない 2 pt にする。
        // 画面の背景は、説明文の下に並ぶ物が無いため、説明文との境目から離れた 40 pt 下で読む。
        let screenBackground = try #require(pixel(image: image, x: 2 * scale, y: (footerFrame.maxY + 40) * scale))
        // 何も描かれていない画像では全部の画素が同じ値になって下の比較が通るため、行のカードの色が画面の背景と違うことを先に確かめる。
        // 12 pt 上は、カードの下の余白 (5 pt) より上で、行の中身の下の余白 (17 pt) より下にあり、カードの色だけの所に当たる。
        #expect(pixel(image: image, x: window.bounds.midX * scale, y: (footerFrame.minY - 12) * scale) != screenBackground)
        // 上下の端は、枠の座標が画素の境目に揃わない時に隣の色が混ざり得るため、2 pt 内側で読む。
        for y in [footerFrame.minY + 2, footerFrame.midY, footerFrame.maxY - 2] {
            #expect(pixel(image: image, x: 2 * scale, y: y * scale) == screenBackground)
        }
    }

    /// `window` の中の一覧に、お気に入り 1 件の行と説明文 (`Section` の `footer`) の 2 つが並ぶのを待ち、下にある説明文の枠を `window` の座標で返す。5 秒待っても並ばない時は nil。
    ///
    /// `footer` は、iOS 26.5 と 27.0 の simulator では補助のビューではなくセルとして並ぶ (2026-12-25 に実測) ため、両方から探す。
    @MainActor
    private func descriptionFooterFrame(window: UIWindow) async throws -> CGRect? {
        // 50 ms ごとに見て並び次第進む。5 秒 (100 回) は、遅い CI の runner でも並び終えるように余裕を見た上限。
        for _ in 0 ..< 100 {
            window.layoutIfNeeded()
            if let list = collectionView(view: window) {
                let frames = (list.visibleCells + list.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionFooter))
                    .map { $0.convert($0.bounds, to: window) }
                if frames.count == 2 {
                    return frames.max { $0.minY < $1.minY }
                }
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    /// `view` とその下の階層から、SwiftUI の `List` が中で使う `UICollectionView` を探して返す。無ければ nil。
    @MainActor
    private func collectionView(view: UIView) -> UICollectionView? {
        view as? UICollectionView ?? view.subviews.lazy.compactMap { collectionView(view: $0) }.first
    }

    /// `image` の左上から (`x`, `y`) 画素の位置の色を、赤・緑・青・不透明度の順の 0 から 255 の値で返す。画像の外の時は nil。
    private func pixel(image: CGImage, x: CGFloat, y: CGFloat) -> [UInt8]? {
        guard let croppedImage = image.cropping(to: CGRect(x: x.rounded(.down), y: y.rounded(.down), width: 1, height: 1)) else {
            return nil
        }
        guard let context = CGContext(
            data: nil,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.draw(croppedImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return context.data.map { [UInt8](UnsafeRawBufferPointer(start: $0, count: 4)) }
    }
}
