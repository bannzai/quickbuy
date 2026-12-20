import Foundation
import Testing
import UIKit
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

    /// 先頭 (店の ID か言語の区切りが前に 1 つ付く時は 2 番目) が決済の区切り (`checkouts` か `checkout`) で、その後ろに `thank-you` か `thank_you` があるパスは、支払いを終えたページ。
    /// 新しい決済の形 (`/checkouts/cn/{値}/…`)、言語の区切りが後ろに付く形、店の ID が前に付く古い形、言語の区切りが前に付く形、クエリ付き、大文字を含む形を並べる。
    @Test(arguments: [
        "https://mori-coffee.example/checkouts/cn/hWN1a2/thank-you",
        "https://mori-coffee.example/checkouts/cn/hWN1a2/thank_you",
        "https://mori-coffee.example/checkouts/cn/hWN1a2/ja-jp/thank-you",
        "https://mori-coffee.example/ja-jp/checkouts/cn/hWN1a2/thank-you",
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
    /// 店のページのハンドルに `checkout` と `thank-you` を含むページ (決済の区切りが先頭に無い) と、`thank-you` が決済の区切りより前にあるページも完了としない。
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
        "https://mori-coffee.example/collections/checkout/products/thank-you",
        "https://mori-coffee.example/blogs/news/checkout/thank-you",
        "https://mori-coffee.example/pages/checkout-guide/checkout/thank-you",
        "https://mori-coffee.example/thank-you/checkouts/cn/hWN1a2",
        "https://mori-coffee.example/12345678/products/thank_you",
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

    /// 1 回開いた間に支払いを終えたページを 2 回読んでも、日時は 1 回目のまま書き直さない (2 回目は保存せずに保存し終えたと返す)。
    @Test func 一度保存した後は支払いを終えたページを読み直しても日時を書き直さない() throws {
        let fileURL = try fileURLWithCartInFavorites()
        let completedURL = try #require(URL(string: "https://mori-coffee.example/checkouts/cn/hWN1a2/thank-you"))
        let isRecordedFirst = recordFavoritePurchaseOnceIfCheckoutCompleted(url: completedURL, favoriteID: purchasedFavoriteID, isPurchaseRecorded: false, now: purchasedAt, fileURL: fileURL)
        #expect(isRecordedFirst)
        #expect(
            recordFavoritePurchaseOnceIfCheckoutCompleted(
                url: completedURL,
                favoriteID: purchasedFavoriteID,
                isPurchaseRecorded: isRecordedFirst,
                now: purchasedAt.addingTimeInterval(60),
                fileURL: fileURL
            )
        )
        #expect(try loadFavorites(fileURL: fileURL).map(\.lastPurchasedAt) == [purchasedAt, nil])
    }

    /// 一度保存した後に支払いを終えたページでないページ (店のトップ等) へ移っても、保存し終えたと返し続け、保存先を書き直さない。
    @Test func 一度保存した後は支払いを終えたページでないページへ移っても保存し終えたと返す() throws {
        let fileURL = try fileURLWithCartInFavorites()
        let savedDataBefore = try Data(contentsOf: fileURL)
        #expect(
            recordFavoritePurchaseOnceIfCheckoutCompleted(
                url: try #require(URL(string: "https://mori-coffee.example/")),
                favoriteID: purchasedFavoriteID,
                isPurchaseRecorded: true,
                now: purchasedAt,
                fileURL: fileURL
            )
        )
        #expect(try Data(contentsOf: fileURL) == savedDataBefore)
    }

    /// 支払いを終える前のページの後に支払いを終えたページに変わった時は、そこで保存する。
    @Test func 支払いを終える前のページの後に支払いを終えたページで保存する() throws {
        let fileURL = try fileURLWithCartInFavorites()
        let isRecordedBeforePayment = recordFavoritePurchaseOnceIfCheckoutCompleted(
            url: try #require(URL(string: "https://mori-coffee.example/checkouts/cn/hWN1a2/payment")),
            favoriteID: purchasedFavoriteID,
            isPurchaseRecorded: false,
            now: cartInAt,
            fileURL: fileURL
        )
        #expect(!isRecordedBeforePayment)
        #expect(
            recordFavoritePurchaseOnceIfCheckoutCompleted(
                url: try #require(URL(string: "https://mori-coffee.example/checkouts/cn/hWN1a2/thank-you")),
                favoriteID: purchasedFavoriteID,
                isPurchaseRecorded: isRecordedBeforePayment,
                now: purchasedAt,
                fileURL: fileURL
            )
        )
        #expect(try loadFavorites(fileURL: fileURL).map(\.lastPurchasedAt) == [purchasedAt, nil])
    }

    /// 保存に失敗した時 (お気に入りが削除されていた時) は保存し終えていないと返し、次に URL が変わった時に試み直せる。
    @Test func 保存に失敗した後は次のURLの変化で試み直す() throws {
        let fileURL = try fileURLWithCartInFavorites()
        let completedURL = try #require(URL(string: "https://mori-coffee.example/checkouts/cn/hWN1a2/thank-you"))
        let isRecordedAfterFailure = recordFavoritePurchaseOnceIfCheckoutCompleted(url: completedURL, favoriteID: UUID(), isPurchaseRecorded: false, now: purchasedAt, fileURL: fileURL)
        #expect(!isRecordedAfterFailure)
        #expect(
            recordFavoritePurchaseOnceIfCheckoutCompleted(
                url: completedURL,
                favoriteID: purchasedFavoriteID,
                isPurchaseRecorded: isRecordedAfterFailure,
                now: purchasedAt,
                fileURL: fileURL
            )
        )
        #expect(try loadFavorites(fileURL: fileURL).map(\.lastPurchasedAt) == [purchasedAt, nil])
    }

    // MARK: - 購入画面の遷移先

    /// Web のページのスキーム (大文字を含む) はこの画面で開く。
    @Test(arguments: [
        "http://mori-coffee.example/cart",
        "https://mori-coffee.example/checkouts/cn/hWN1a2",
        "HTTPS://shop.app/pay",
        "about:blank",
        "blob:https://mori-coffee.example/0c1d",
        "data:text/html,checkout",
    ])
    func Webのページの遷移は開く(urlString: String) throws {
        #expect(isPurchaseWebViewNavigationAllowed(url: try #require(URL(string: urlString))))
    }

    /// Web のページでないスキーム (電話・メール・他のアプリ・似た名前のスキーム) と、スキームの無い URL・nil は開かない。
    @Test(arguments: [
        "tel:117",
        "mailto:shop@mori-coffee.example",
        "shopify://checkout",
        "httpx://mori-coffee.example/cart",
        "https-app://mori-coffee.example/cart",
        "mori-coffee.example/cart",
    ])
    func Webのページでない遷移は開かない(urlString: String) throws {
        #expect(!isPurchaseWebViewNavigationAllowed(url: try #require(URL(string: urlString))))
    }

    /// URL の無い遷移は開かない。
    @Test func URLの無い遷移は開かない() {
        #expect(!isPurchaseWebViewNavigationAllowed(url: nil))
    }

    // MARK: - 通知のタップで開く購入画面

    /// 求められた識別子のお気に入りが保存されていれば、保存済みの値を返す。
    @Test func 保存されているお気に入りを購入画面に渡す() throws {
        #expect(favoriteOfPurchaseScreen(favoriteID: otherFavoriteID, fileURL: try fileURLWithCartInFavorites())?.id == otherFavoriteID)
    }

    /// 削除済みのお気に入りと、読めない保存先では、購入画面を開かない (nil を返す)。
    @Test func 削除済みのお気に入りと読めない保存先では購入画面を開かない() throws {
        #expect(favoriteOfPurchaseScreen(favoriteID: UUID(), fileURL: try fileURLWithCartInFavorites()) == nil)
        let brokenFileURL = temporaryFavoritesFileURL()
        try Data("not json".utf8).write(to: brokenFileURL)
        #expect(favoriteOfPurchaseScreen(favoriteID: purchasedFavoriteID, fileURL: brokenFileURL) == nil)
    }

    /// 開く URL がある時は通知が指すお気に入りの識別子を返し、開く URL が無い時 (削除済み・タップ以外の操作) は nil を返す。
    @Test func 開くURLがある時だけ通知が指すお気に入りを購入画面に求める() throws {
        let userInfo: [AnyHashable: Any] = [favoriteNotificationFavoriteIDKey: purchasedFavoriteID.uuidString]
        #expect(
            favoriteIDOfPurchaseScreenForNotificationResponse(openingURL: try #require(URL(string: "https://mori-coffee.example/cart/add?id=70881412&quantity=1")), userInfo: userInfo)
                == purchasedFavoriteID
        )
        #expect(favoriteIDOfPurchaseScreenForNotificationResponse(openingURL: nil, userInfo: userInfo) == nil)
    }

    /// `results` を先頭から 1 つずつ返す試みで `repeatPurchaseScreenPresentationAttempts` を実行し、返した値と、試みた回数・試みの間に待った回数を返す。
    /// `results` を使い切った後の試みは `.waitingForTransition` を返す。
    @MainActor
    private func repeatAttempts(results: [PurchaseScreenPresentationAttemptResult]) async -> (isPresented: Bool, attemptCount: Int, waitCount: Int) {
        var attemptCount = 0
        var waitCount = 0
        // タプルの要素は左から順に評価されるため、試みを繰り返し終えてから回数を読む。
        return (
            await repeatPurchaseScreenPresentationAttempts {
                defer { attemptCount += 1 }
                return attemptCount < results.count ? results[attemptCount] : .waitingForTransition
            } waitBeforeNextAttempt: {
                waitCount += 1
            },
            attemptCount,
            waitCount
        )
    }

    /// 出せる状態なら最初の試みで出し、待たない。
    @Test @MainActor func 出せる状態なら待たずに購入画面を出す() async {
        #expect(await repeatAttempts(results: [.presented]) == (isPresented: true, attemptCount: 1, waitCount: 0))
    }

    /// アプリのアラートが、画面の動きを待つ上限 (30 回) を超えて出ていても、閉じた後に購入画面を出す (https://github.com/bannzai/quickbuy/issues/130 )。
    @Test @MainActor func アラートを閉じるまで上限を超えて待っても購入画面を出す() async {
        #expect(await repeatAttempts(results: Array(repeating: .waitingForUserResponse, count: 100) + [.presented]) == (isPresented: true, attemptCount: 101, waitCount: 100))
    }

    /// 画面の動きを待つ試みは 30 回で諦め、購入画面を出さない。
    @Test @MainActor func 画面の動きは30回まで待って諦める() async {
        #expect(await repeatAttempts(results: Array(repeating: .waitingForTransition, count: 30) + [.presented]) == (isPresented: false, attemptCount: 30, waitCount: 30))
    }

    /// アラートを待った回数は画面の動きを待つ上限に数えない。画面の動きを 29 回待った後でもアラートの間は待ち続け、30 回目の画面の動きで諦める。
    @Test @MainActor func アラートを待った回数は画面の動きの上限に数えない() async {
        let waitingResults: [PurchaseScreenPresentationAttemptResult] = Array(repeating: .waitingForTransition, count: 29) + Array(repeating: .waitingForUserResponse, count: 50)
        #expect(await repeatAttempts(results: waitingResults + [.presented]) == (isPresented: true, attemptCount: 80, waitCount: 79))
        #expect(await repeatAttempts(results: waitingResults + [.waitingForTransition, .presented]) == (isPresented: false, attemptCount: 80, waitCount: 80))
    }

    /// アラートを待っている間に後から別の購入画面が求められたら、この求めでは待たずに諦め、アラートが閉じても出さない。
    @Test @MainActor func 後から別の購入画面が求められたら待つのをやめる() async {
        #expect(await repeatAttempts(results: Array(repeating: .waitingForUserResponse, count: 50) + [.superseded, .presented]) == (isPresented: false, attemptCount: 51, waitCount: 50))
    }

    /// 見本のお気に入りで作った購入画面。一番上の画面の種類による決め方のテストに使う。
    @MainActor
    private func samplePurchaseScreen() -> PurchaseScreenHostingController {
        PurchaseScreenHostingController(rootView: PurchaseScreenView(favorite: titleFavorite, favoritesFileURL: temporaryFavoritesFileURL()) {})
    }

    /// アプリのアラート (購入画面が出したのでないダイアログ) が一番上なら、利用者の答えを待つ (https://github.com/bannzai/quickbuy/issues/130 )。
    @Test @MainActor func アプリのアラートが一番上なら利用者の答えを待つ() {
        let step = decidePurchaseScreenPresentationStep(topmost: UIAlertController(title: "削除しますか", message: nil, preferredStyle: .alert), presenterOfTopmost: UIViewController(), isLatestRequest: true)
        guard case .waitForAppAlert = step else {
            Issue.record("waitForAppAlert でない: \(step)")
            return
        }
        #expect(step.attemptResult == .waitingForUserResponse)
    }

    /// 購入画面が出したダイアログが一番上なら、アプリのアラートと違って待たず、ダイアログごと購入画面を閉じる。
    @Test @MainActor func 購入画面のダイアログが一番上ならダイアログごと閉じる() {
        let purchaseScreen = samplePurchaseScreen()
        let step = decidePurchaseScreenPresentationStep(topmost: UIAlertController(title: "続けますか", message: nil, preferredStyle: .alert), presenterOfTopmost: purchaseScreen, isLatestRequest: true)
        guard case .closeDialogAndPurchaseScreen(let closingPurchaseScreen) = step else {
            Issue.record("closeDialogAndPurchaseScreen でない: \(step)")
            return
        }
        #expect(closingPurchaseScreen === purchaseScreen)
        #expect(step.attemptResult == .waitingForTransition)
    }

    /// 購入画面が一番上なら、閉じてから出し直す。
    @Test @MainActor func 購入画面が一番上なら閉じる() {
        let purchaseScreen = samplePurchaseScreen()
        let step = decidePurchaseScreenPresentationStep(topmost: purchaseScreen, presenterOfTopmost: UIViewController(), isLatestRequest: true)
        guard case .closePurchaseScreen(let closingPurchaseScreen) = step else {
            Issue.record("closePurchaseScreen でない: \(step)")
            return
        }
        #expect(closingPurchaseScreen === purchaseScreen)
        #expect(step.attemptResult == .waitingForTransition)
    }

    /// アラートでも購入画面でもない画面が一番上なら、その上に購入画面を出す。
    @Test @MainActor func ほかの画面が一番上ならその上に出す() {
        let topmost = UIViewController()
        let step = decidePurchaseScreenPresentationStep(topmost: topmost, presenterOfTopmost: nil, isLatestRequest: true)
        guard case .present(let presentingViewController) = step else {
            Issue.record("present でない: \(step)")
            return
        }
        #expect(presentingViewController === topmost)
        #expect(step.attemptResult == .presented)
    }

    /// 出せる画面が無い (窓がまだ無い・画面が出る・閉じる途中) なら、画面の動きを待つ。
    @Test @MainActor func 出せる画面が無ければ画面の動きを待つ() {
        let step = decidePurchaseScreenPresentationStep(topmost: nil, presenterOfTopmost: nil, isLatestRequest: true)
        guard case .waitForTransition = step else {
            Issue.record("waitForTransition でない: \(step)")
            return
        }
        #expect(step.attemptResult == .waitingForTransition)
    }

    /// 最新の求めでなければ、一番上がほかの画面 (出せる状態) でもアプリのアラートでも、出さずに諦める。
    @Test @MainActor func 最新の求めでなければ一番上の画面によらず諦める() {
        for topmost in [UIViewController(), UIAlertController(title: "削除しますか", message: nil, preferredStyle: .alert)] {
            let step = decidePurchaseScreenPresentationStep(topmost: topmost, presenterOfTopmost: nil, isLatestRequest: false)
            guard case .superseded = step else {
                Issue.record("superseded でない: \(step)")
                continue
            }
            #expect(step.attemptResult == .superseded)
        }
    }

    /// 2 回目の求めを始めると 1 回目の求めは最新でなくなり、2 回目の求めが最新になる。
    @Test func 後の求めを始めると前の求めは最新でなくなる() {
        var requests = PurchaseScreenRequests()
        let firstRequestID = requests.beginRequest()
        #expect(requests.isLatest(requestID: firstRequestID))
        let secondRequestID = requests.beginRequest()
        #expect(!requests.isLatest(requestID: firstRequestID))
        #expect(requests.isLatest(requestID: secondRequestID))
    }

    /// まだ求めを始めていない時は、どの識別子も最新でない。
    @Test func 求めを始める前はどの識別子も最新でない() {
        #expect(!PurchaseScreenRequests().isLatest(requestID: UUID()))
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
    func 最後に購入した日は日本語のほかの八つの言語で訳が引ける(localeIdentifier: String) {
        let text = lastPurchasedText(lastPurchasedAt: purchasedAt, now: purchasedAt, calendar: tokyoCalendar, locale: Locale(identifier: localeIdentifier), region: nil)
        #expect(!text.contains("前回の購入"), "\(localeIdentifier): \(text)")
    }

    /// Web のページのダイアログの答えは、続けて返しても最初の 1 つだけが WebKit に届く (WebKit は completionHandler を 2 度呼ぶと例外を投げる)。
    @Test @MainActor func ダイアログの答えは最初の1つだけを返す() {
        var receivedAnswers: [String?] = []
        let dialogCompletion = WebPageDialogCompletion { receivedAnswers.append($0) }
        dialogCompletion.complete(enteredText: "200g")
        dialogCompletion.complete(enteredText: nil)
        dialogCompletion.complete(enteredText: "")
        #expect(receivedAnswers == ["200g"])
    }

    /// ボタンを押さずにダイアログが消えて答えが返らないまま解放された時は、キャンセル (nil) を返す (返さないと WebKit が例外を投げる)。
    // 返さない作りに壊れた時にテストが待ち続けないよう、時間の上限を付ける (Swift Testing の上限の最小の単位が 1 分)。
    @Test(.timeLimit(.minutes(1))) @MainActor func 答えを返さずに解放されたらキャンセルを返す() async {
        #expect(await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            _ = WebPageDialogCompletion { continuation.resume(returning: $0) }
        } == nil)
    }

    // MARK: - 購入画面の題

    /// 店の外へ移った時も含め、題は今表示しているページのドメインになる。利用者がどのサイトに入力しているかを確かめられるようにするため。
    @Test(arguments: [
        ("https://mori-coffee.example/cart", "mori-coffee.example"),
        ("https://shopify.com/authentication/123/login", "shopify.com"),
        ("http://shop-pay-login.evil.example/", "shop-pay-login.evil.example"),
    ])
    func 題は今のページのドメイン(pageURLText: String, expectedTitle: String) throws {
        #expect(purchaseScreenTitle(pageURL: try #require(URL(string: pageURLText)), favorite: titleFavorite) == expectedTitle)
    }

    /// 読み込む前は、題は開いたお気に入りの店のドメインになる (空の題にしない)。
    @Test func 読み込む前の題は店のドメイン() {
        #expect(purchaseScreenTitle(pageURL: nil, favorite: titleFavorite) == "mori-coffee.example")
    }

    /// ドメインの無いページでは、店のページと読み違えないよう、題に店のドメインを出さずスキームを出す。
    @Test(arguments: [("about:blank", "about:"), ("data:text/html,hello", "data:")])
    func ドメインの無いページでは題はスキーム(pageURLText: String, expectedTitle: String) throws {
        #expect(purchaseScreenTitle(pageURL: try #require(URL(string: pageURLText)), favorite: titleFavorite) == expectedTitle)
    }

    /// 題のテストに使う、店のドメインが mori-coffee.example のお気に入り。
    private var titleFavorite: Favorite {
        Favorite(
            id: purchasedFavoriteID,
            name: "コーヒー豆",
            imageURL: nil,
            quantity: 1,
            product: .shopify(ShopifyProduct(shopDomain: "mori-coffee.example", variantID: "70881412")),
            reminder: nil,
            lastCartInAt: nil
        )
    }
}
