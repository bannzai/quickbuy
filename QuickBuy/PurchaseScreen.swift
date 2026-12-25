import SwiftUI
import WebKit

/// Shopify の店の購入画面 (決済の画面) で、支払いを終えた後のページ (サンクスページ) の URL なら true を返す。アプリの中の購入画面 (`PurchaseScreenView`) が、画面の URL が変わるたびに呼ぶ。
///
/// 見るのは URL のパスだけで、ホスト・クエリ・ページの中身は見ない (店の独自ドメインと myshopify.com のドメインの間で移ることがあるため、ホストは条件にしない。`Shared/ShopifyCartAdd.swift` の document コメント)。
/// パスの先頭の区切りが `checkouts` (または `checkout`) で、その後ろに `thank-you` か `thank_you` の区切りがある時に true。
/// 先頭に店の ID (数字だけ) か言語 (`ja`・`ja-jp` の形) の区切りが 1 つ付いた形も、決済の区切りが 2 番目にあれば true。
/// 商品・コレクション・ページのハンドルとして `checkout` や `thank-you` を含む店のページ (`/products/thank-you`・`/collections/checkout/products/thank-you`) は、決済の区切りが先頭に無いため false。
///
/// 形の出典: Shopify はサンクスページの URL の形を公式の文書で約束していない。Shopify のコミュニティの回答 (2026-12-19 に検索) では、
/// `https://{店のドメイン}/checkouts/cn/{購入ごとに変わる値}/thank_you` の形 (https://community.shopify.com/t/url/363378 ) と、
/// `thank-you` の形もあること (https://community.shopify.com/t/thank-you-page-url/394737 ) が書かれている。
/// 未確認: 本物の購入で支払いを終えた時の URL はまだ見ていない (agent は支払いができないため。TestFlight で owner が確かめる。https://github.com/bannzai/quickbuy/issues/95 )。
func isShopifyCheckoutCompletedURL(url: URL) -> Bool {
    let pathComponents = url.pathComponents.filter { $0 != "/" }.map { $0.lowercased() }
    guard let checkoutIndex = pathComponents.prefix(2).firstIndex(where: { ["checkouts", "checkout"].contains($0) }),
          checkoutIndex == 0 || pathComponents[0].wholeMatch(of: #/[0-9]+|[a-z]{2}(-[a-z]{2})?/#) != nil
    else {
        return false
    }
    return pathComponents[(checkoutIndex + 1)...].contains { ["thank-you", "thank_you"].contains($0) }
}

/// アプリの中の購入画面の URL が `url` に変わった時に呼び、支払いを終えたページ (`isShopifyCheckoutCompletedURL(url:)`) なら、識別子が `favoriteID` のお気に入りを `now` に購入したこととして保存して true を返す。
///
/// 支払いを終えたページでない時は何も保存せずに false を返す。URL は保存もログへの出力もしない (保存するのは日時だけ。documents/adr/0005)。
/// その識別子のお気に入りが保存されていない時は `FavoriteStoreError.favoriteNotFound` を投げる。
func recordFavoritePurchaseIfCheckoutCompleted(url: URL, favoriteID: UUID, now: Date, fileURL: URL) throws -> Bool {
    guard isShopifyCheckoutCompletedURL(url: url) else {
        return false
    }
    try recordFavoritePurchase(id: favoriteID, now: now, fileURL: fileURL)
    return true
}

/// アプリの中の購入画面を 1 回開いた間に、画面の URL が `url` に変わった時に呼び、最後に購入した日時を保存し終えているかを返す。
///
/// `isPurchaseRecorded` は、この画面を開いてから前の呼び出しまでに保存し終えていれば true。true の時は保存せずに true を返し、同じ画面で支払いを終えたページを読み直しても日時を書き直さない。
/// false の時は `recordFavoritePurchaseIfCheckoutCompleted` で保存を試み、保存したら true、支払いを終えたページでない時と保存に失敗した時は false を返す (失敗した時は、次に URL が変わった時に試み直す)。
/// 保存に失敗しても利用者には知らせない。支払いは店の側で終わっているため画面は止めず、最後に購入した日が付かないだけにする (documents/DIRECTION.md「決めたこと」の 2026-12-19 の行)。
func recordFavoritePurchaseOnceIfCheckoutCompleted(url: URL, favoriteID: UUID, isPurchaseRecorded: Bool, now: Date, fileURL: URL) -> Bool {
    isPurchaseRecorded || ((try? recordFavoritePurchaseIfCheckoutCompleted(url: url, favoriteID: favoriteID, now: now, fileURL: fileURL)) ?? false)
}

/// アプリの中の購入画面でこの画面のまま開く遷移先なら true を返す。Web のページ (http・https・about・blob・data) の URL だけを開き、
/// ほかのスキーム (他のアプリを開く URL・電話・メール等) と、スキームの無い URL・nil は開かない。
///
/// 店のドメインの外 (決済の事業者・Shop Pay のログイン等) の Web のページも開く。決済の途中で店のドメインの外へ移るため (documents/DIRECTION.md「決めたこと」の 2026-12-19 の行)。
func isPurchaseWebViewNavigationAllowed(url: URL?) -> Bool {
    ["http", "https", "about", "blob", "data"].contains(url?.scheme?.lowercased() ?? "")
}

/// 保存先 `fileURL` から、識別子が `favoriteID` のお気に入りを読んで返す。購入画面 (Amazon の商品はカートに入れる画面) を開く直前に、保存済みの最新の値を得るために使う。
/// 保存されていない (削除済み) 時と、保存先を読めない時は nil を返す (何も開かない)。
func favoriteOfPurchaseScreen(favoriteID: UUID, fileURL: URL) -> Favorite? {
    try? loadFavorites(fileURL: fileURL).first { $0.id == favoriteID }
}

/// アプリの中で開く、Shopify の店の購入画面。保存済みのお気に入りから組み立てた URL (`openingURL(favorite:)`) を開き、支払いの操作は利用者が店の画面で行う。
///
/// 画面の URL が支払いを終えたページに変わった時に、そのお気に入りの最後に購入した日時を保存する (1 回開いた間に 1 度だけ)。
/// ページの中身は読まず、スクリプトも差し込まない。ページが出すダイアログは利用者に見せて答えを返すだけにする (documents/adr/0005)。上のバーに、閉じるボタンと、同じお気に入りの購入画面を外のブラウザで開き直すボタンを置く。
struct PurchaseScreenView: View {
    /// 開くお気に入り (開いた時点の保存済みの値)。
    let favorite: Favorite
    /// お気に入りの保存先のファイルの URL。最後に購入した日時を書く。
    let favoritesFileURL: URL

    /// この画面を閉じる処理。画面を出した側 (`presentPurchaseScreen`) が渡す。
    let close: () -> Void

    /// 外のブラウザ (既定のブラウザ) で開き直す処理。
    @Environment(\.openURL) private var openURL
    /// この画面を開いている間に、最後に購入した日時を保存したら true。同じ画面で支払いを終えたページを読み直しても日時を書き直さない。
    @State private var isPurchaseRecorded = false
    /// 今表示しているページ (読み込みが確定したページ) の URL。上のバーの題に、そのドメインを出すためだけに持ち、保存・ログ・計測に載せない。
    @State private var pageURL: URL?

    /// 店の購入画面と、閉じる・外のブラウザで開くボタン。
    var body: some View {
        NavigationStack {
            Group {
                if let favoriteOpeningURL = openingURL(favorite: favorite) {
                    PurchaseWebView(initialURL: favoriteOpeningURL, onPageCommit: { committedPageURL in
                        pageURL = committedPageURL
                    }) { pageURL in
                        isPurchaseRecorded = recordFavoritePurchaseOnceIfCheckoutCompleted(
                            url: pageURL,
                            favoriteID: favorite.id,
                            isPurchaseRecorded: isPurchaseRecorded,
                            now: .now,
                            fileURL: favoritesFileURL
                        )
                    }
                    .ignoresSafeArea(edges: .bottom)
                }
            }
            .navigationTitle(purchaseScreenTitle(pageURL: pageURL, favorite: favorite))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("閉じる") {
                        close()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if let favoriteOpeningURL = openingURL(favorite: favorite) {
                        // 開き直すのは保存済みのお気に入りから組み立て直した URL で、表示中のページの URL (決済の識別子を含むことがある) は外へ渡さない。
                        Button {
                            close()
                            openURL(favoriteOpeningURL)
                        } label: {
                            Label("ブラウザで開く", systemImage: "safari")
                        }
                        .accessibilityIdentifier("purchaseScreenOpenInBrowserButton")
                    }
                }
            }
        }
    }
}

/// 購入画面の上のバーの題。今表示しているページ `pageURL` のドメインを返す。読み込む前 (`pageURL` が nil) は、開いたお気に入り `favorite` の店のドメインを返す。
/// ドメインの無いページでは、店のページと読み違えないよう店のドメインを出さず、スキームを返す (`pageDomainText(pageURL:)`)。
///
/// アプリの中の画面にはアドレスバーが無く、店のページから店の外 (ログインの `shopify.com` 等) へ移れるため、今どのサイトに入力しているかを利用者が確かめられるよう、移った先のドメインを出す。
func purchaseScreenTitle(pageURL: URL?, favorite: Favorite) -> String {
    guard let pageURL else {
        return shopDomainText(favorite: favorite)
    }
    return pageDomainText(pageURL: pageURL)
}

/// 購入画面に表示しているページ `pageURL` を利用者に示す文。ドメインを返し、ドメインの無いページ (`about:`・`data:`) ではスキームに `:` を付けた文 (`data:` 等) を返す。
func pageDomainText(pageURL: URL) -> String {
    guard let pageHost = pageURL.host(), !pageHost.isEmpty else {
        return "\(pageURL.scheme ?? ""):"
    }
    return pageHost
}

/// アプリの中の購入画面 (`PurchaseScreenView`) を出す UIKit の画面。SwiftUI のシートの上にも重ねて出すため UIKit の画面にしている (`presentPurchaseScreen`)。
final class PurchaseScreenHostingController: UIHostingController<PurchaseScreenView> {
    /// この画面を閉じ終えた時 (「閉じる」・「ブラウザで開く」・下へのスワイプ) に呼ぶ処理。
    var onDismiss: (() -> Void)?

    /// 画面が消えた時に、この画面が閉じられたのなら `onDismiss` を呼ぶ。
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed {
            onDismiss?()
        }
    }
}

/// 前面の窓で一番上に出ている画面のうち、今すぐ別の画面を重ねて出せるものを返す。出る途中・閉じる途中の画面がある時と、窓がまだ無い時は nil。
@MainActor
func topmostPresentableViewController() -> UIViewController? {
    guard var topViewController = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .flatMap(\.windows)
        .first(where: \.isKeyWindow)?
        .rootViewController
    else {
        return nil
    }
    while let presentedViewController = topViewController.presentedViewController {
        topViewController = presentedViewController
    }
    return topViewController.isBeingPresented || topViewController.isBeingDismissed || topViewController.view.window == nil ? nil : topViewController
}

/// お気に入り `favorite` のアプリの中の購入画面を、一番上に出ている画面 (タブ・編集・追加・設定・オンボーディング等) の上に重ねて出し、出せたら true を返す。
///
/// 下に出ていた画面は閉じないため、購入画面を閉じると元の画面 (入力の途中の値を含む) に戻る (documents/DIRECTION.md「決めたこと」の 2026-12-19 のレビューの行)。
/// 購入画面が既に一番上に出ている時は、それを閉じてから出し直す (最初の URL から読み込み直す)。購入画面を閉じ終えた時に `onDismiss` を呼ぶ。
/// 購入画面の Web のページのダイアログが出ている時は、ダイアログごと購入画面を閉じてから出し直す (ページへの答えはキャンセルになる。`WebPageDialogCompletion`)。
/// 購入画面のものでないダイアログ (アプリのアラート) が出ている時は、利用者がいつ答えるか分からないため、時間の上限を設けずに閉じられるまで待ち、閉じられた後に出す。
/// 通知のタップでアプリが起動した直後と、ほかの画面が出る・閉じる途中は出せないため、出せる状態になるまで待ち、待ちきれなければ出さずに false を返す (`repeatPurchaseScreenPresentationAttempts`)。
/// 待っている間に `isLatestRequest` が false を返すようになったら (後から別の購入画面か Amazon のカートに入れる画面が求められたら)、出さずに false を返す。アラートを長く待つ間に求めが重なっても、アラートが閉じた後に、最後の求めでない購入画面を出さないため。
@MainActor
func presentPurchaseScreen(favorite: Favorite, favoritesFileURL: URL, isLatestRequest: () -> Bool, onDismiss: @escaping () -> Void) async -> Bool {
    await repeatPurchaseScreenPresentationAttempts {
        let topmost = topmostPresentableViewController()
        let step = decidePurchaseScreenPresentationStep(topmost: topmost, presenterOfTopmost: topmost?.presentingViewController, isLatestRequest: isLatestRequest())
        switch step {
        case .superseded, .waitForAppAlert, .waitForTransition:
            break
        case .closeDialogAndPurchaseScreen(let shownPurchaseScreen):
            // 1 度目の dismiss は購入画面の上のダイアログだけを閉じるため、閉じ終えた後に購入画面も閉じる。
            shownPurchaseScreen.dismiss(animated: false) {
                shownPurchaseScreen.dismiss(animated: false)
            }
        case .closePurchaseScreen(let shownPurchaseScreen):
            shownPurchaseScreen.dismiss(animated: false)
        case .present(let presentingViewController):
            let purchaseScreen = PurchaseScreenHostingController(rootView: PurchaseScreenView(favorite: favorite, favoritesFileURL: favoritesFileURL) {})
            purchaseScreen.rootView = PurchaseScreenView(favorite: favorite, favoritesFileURL: favoritesFileURL) { [weak purchaseScreen] in
                purchaseScreen?.dismiss(animated: true)
            }
            purchaseScreen.onDismiss = onDismiss
            presentingViewController.present(purchaseScreen, animated: true)
        }
        return step.attemptResult
    } waitBeforeNextAttempt: {
        // 100 ミリ秒ごとに試す。画面が出る・閉じる動きは 1 秒に満たないため、それより十分に細かい間隔にした見込みの値で、実測していない。
        try? await Task.sleep(for: .milliseconds(100))
    }
}

/// 購入画面を出す 1 回の試み (`presentPurchaseScreen`) で、一番上の画面に対して行うこと。
enum PurchaseScreenPresentationStep {
    /// 後から別の購入画面か Amazon のカートに入れる画面が求められたため、何もせずに諦める。
    case superseded
    /// 購入画面の Web のページのダイアログが出ているため、ダイアログごと購入画面を閉じる。
    case closeDialogAndPurchaseScreen(PurchaseScreenHostingController)
    /// アプリのアラートが出ているため、利用者の答えを奪わないよう、アラートの上に購入画面を重ねずに待つ。
    case waitForAppAlert
    /// 購入画面が既に出ているため、閉じてから出し直す。
    case closePurchaseScreen(PurchaseScreenHostingController)
    /// この画面の上に購入画面を出す。
    case present(presentingViewController: UIViewController)
    /// 窓がまだ無い・画面が出る・閉じる途中のため、何もせずに待つ。
    case waitForTransition

    /// このことを行った後の試みの結果。
    var attemptResult: PurchaseScreenPresentationAttemptResult {
        switch self {
        case .superseded:
            .superseded
        case .waitForAppAlert:
            .waitingForUserResponse
        case .present:
            .presented
        case .closeDialogAndPurchaseScreen, .closePurchaseScreen, .waitForTransition:
            .waitingForTransition
        }
    }
}

/// 一番上に出ている画面 `topmost` (出せない状態なら nil。`topmostPresentableViewController`) と、それを出した画面 `presenterOfTopmost`、この求めが最新か `isLatestRequest` から、購入画面を出す 1 回の試みで行うことを決める。
@MainActor
func decidePurchaseScreenPresentationStep(topmost: UIViewController?, presenterOfTopmost: UIViewController?, isLatestRequest: Bool) -> PurchaseScreenPresentationStep {
    if !isLatestRequest {
        return .superseded
    }
    if topmost is UIAlertController {
        if let shownPurchaseScreen = presenterOfTopmost as? PurchaseScreenHostingController {
            return .closeDialogAndPurchaseScreen(shownPurchaseScreen)
        }
        return .waitForAppAlert
    }
    if let shownPurchaseScreen = topmost as? PurchaseScreenHostingController {
        return .closePurchaseScreen(shownPurchaseScreen)
    }
    if let topmost {
        return .present(presentingViewController: topmost)
    }
    return .waitForTransition
}

/// 購入画面の求めの識別子を発行し、最後に発行したものを覚える。購入画面を出すのを待っている間に後から別の購入画面か Amazon のカートに入れる画面が求められたら、前の求めでは出さないために使う。
struct PurchaseScreenRequests {
    /// 最後に発行した識別子。まだ発行していない時は nil。
    private var latestRequestID: UUID?

    /// 新しい求めの識別子を発行し、最後の求めにする。
    mutating func beginRequest() -> UUID {
        let requestID = UUID()
        latestRequestID = requestID
        return requestID
    }

    /// `requestID` が最後に発行した求めの識別子なら true を返す。
    func isLatest(requestID: UUID) -> Bool {
        latestRequestID == requestID
    }
}

/// 購入画面を出す 1 回の試み (`presentPurchaseScreen`) の結果。
enum PurchaseScreenPresentationAttemptResult {
    /// 購入画面を出した。
    case presented
    /// アプリのアラートが出ていて、利用者が答えて閉じるのを待っている。
    case waitingForUserResponse
    /// 窓がまだ無い・画面が出る・閉じる途中で、出せる状態になるのを待っている。
    case waitingForTransition
    /// 後から別の購入画面か Amazon のカートに入れる画面が求められたため、この求めでは出さない。
    case superseded
}

/// `attemptPresentation` を、`.presented` を返すまで、試みの間に `waitBeforeNextAttempt` を挟んで繰り返す。`.presented` を返したら true を返す。
/// `.superseded` を返したら、待たずに false を返す。
///
/// 画面の動きを待つ試み (`.waitingForTransition`) が 30 回に達したら、出さずに false を返す。
/// 利用者の答えを待つ試み (`.waitingForUserResponse`) は回数に数えず、上限なく繰り返す (アラートを閉じるまでに時間がかかっても、閉じた後に購入画面を出すため。https://github.com/bannzai/quickbuy/issues/130 )。
@MainActor
func repeatPurchaseScreenPresentationAttempts(attemptPresentation: () -> PurchaseScreenPresentationAttemptResult, waitBeforeNextAttempt: () async -> Void) async -> Bool {
    // 30 回 (100 ミリ秒の間隔で 3 秒) まで待つ。画面が出る・閉じる動きは 1 秒に満たないため、その数倍を上限にした見込みの値で、起動直後に要る時間は実測していない。
    var transitionWaitCount = 0
    while transitionWaitCount < 30 {
        switch attemptPresentation() {
        case .presented:
            return true
        case .superseded:
            return false
        case .waitingForUserResponse:
            break
        case .waitingForTransition:
            transitionWaitCount += 1
        }
        await waitBeforeNextAttempt()
    }
    return false
}

/// 購入画面の Web のページを出す WKWebView。最初に `initialURL` を開き、画面の URL が変わるたびに `onURLChange` を呼び、一番上のページの読み込みが確定するたびに `onPageCommit` を呼ぶ。
///
/// 決済の画面はページを読み込み直さずに URL だけを書き換えることがあると見込み (未確認。Shopify の決済の画面でこの動きは確かめていない)、読み込みの通知ではなく WKWebView の `url` の変化を見る。
/// `url` は KVO で変化を知らせる (Apple の文書「This property is key-value observing (KVO) compliant.」https://developer.apple.com/documentation/webkit/wkwebview/url )。
/// cookie とカートは既定の (永続する) 保存先に置き、続けて開いた時に前に足した物が残るようにする。
struct PurchaseWebView: UIViewRepresentable {
    /// 最初に開く URL (保存済みのお気に入りから組み立てた購入画面の URL)。
    let initialURL: URL
    /// 一番上のページの読み込みが確定した時に、そのページの URL を受け取る処理。
    ///
    /// WKWebView の `url` は読み込みが確定する前から移動先の URL を返し、その間の画面は前のページのままなので、表示中のページを示す題はこちらで更新する。
    let onPageCommit: (URL) -> Void
    /// 画面の URL が変わった時に、変わった後の URL を受け取る処理。
    let onURLChange: (URL) -> Void

    /// 画面の URL の監視と、Web のページからの画面遷移の扱いを持つ `Coordinator` を作る。
    func makeCoordinator() -> Coordinator {
        Coordinator(onPageCommit: onPageCommit, onURLChange: onURLChange)
    }

    /// `initialURL` を読み込み始めた WKWebView を返す。
    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        // Coordinator は監視を持つため、監視の処理からは弱く参照する (強く参照すると、画面を閉じても Coordinator と監視が解放されない)。
        context.coordinator.urlObservation = webView.observe(\.url, options: [.new]) { [weak coordinator = context.coordinator] observedWebView, _ in
            if let pageURL = observedWebView.url {
                coordinator?.onURLChange(pageURL)
            }
        }
        webView.load(URLRequest(url: initialURL))
        return webView
    }

    /// 読み込みが確定した時と画面の URL が変わった時の処理を、最新の `onPageCommit`・`onURLChange` に差し替える。
    func updateUIView(_: WKWebView, context: Context) {
        context.coordinator.onPageCommit = onPageCommit
        context.coordinator.onURLChange = onURLChange
    }

    /// WKWebView の URL の監視と、Web のページからの画面遷移の扱い。
    ///
    /// WKWebView の delegate (`WKNavigationDelegate`・`WKUIDelegate`) が NSObject のクラスのオブジェクトを求めるため、クラスにしている。
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        /// 一番上のページの読み込みが確定した時に呼ぶ処理。
        var onPageCommit: (URL) -> Void
        /// 画面の URL が変わった時に呼ぶ処理。
        var onURLChange: (URL) -> Void
        /// WKWebView の `url` の監視。持っている間だけ監視が続く。
        var urlObservation: NSKeyValueObservation?
        /// 読み込みが確定した一番上のページの URL。まだ確定していない時は nil。ページのダイアログの見出しに使い、保存・ログ・計測に載せない (ADR 0005)。
        var committedPageURL: URL?

        // NSObject を継承したクラスのため、メンバーごとの初期化子が作られず、手で書いている。
        /// 読み込みが確定した時と、画面の URL が変わった時に呼ぶ処理を受け取って作る。
        init(onPageCommit: @escaping (URL) -> Void, onURLChange: @escaping (URL) -> Void) {
            self.onPageCommit = onPageCommit
            self.onURLChange = onURLChange
        }

        /// 一番上のページの読み込みが確定した時に、そのページの URL を `onPageCommit` に渡す。
        func webView(_ webView: WKWebView, didCommit _: WKNavigation!) {
            committedPageURL = webView.url
            if let committedPageURL {
                onPageCommit(committedPageURL)
            }
        }

        /// `isPurchaseWebViewNavigationAllowed(url:)` が許す遷移だけをこの画面で開く。
        func webView(_: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            decisionHandler(isPurchaseWebViewNavigationAllowed(url: navigationAction.request.url) ? .allow : .cancel)
        }

        /// 新しいウィンドウで開くリンク (`target="_blank"`) を、同じ画面で開く。
        func webView(_ webView: WKWebView, createWebViewWith _: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures _: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
            }
            return nil
        }

        /// Web のページの `alert()` を、ページのドメインを見出しにしたダイアログで見せる。
        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
            presentWebPageDialog(webView: webView, pageURL: committedPageURL, frame: frame, message: message, textFieldDefaultText: nil, hasCancelButton: false) { _ in
                completionHandler()
            }
        }

        /// Web のページの `confirm()` を、ページのドメインを見出しにした OK とキャンセルのダイアログで見せ、OK を選んだら true を返す。
        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
            presentWebPageDialog(webView: webView, pageURL: committedPageURL, frame: frame, message: message, textFieldDefaultText: nil, hasCancelButton: true) { enteredText in
                completionHandler(enteredText != nil)
            }
        }

        /// Web のページの `prompt()` を、ページのドメインを見出しにした入力欄付きのダイアログで見せ、OK を選んだら入力した文字を返す。
        func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (String?) -> Void) {
            // ページが初めの文字を渡さない時は、空の入力欄にする (Safari の prompt() と同じ見え方)。
            presentWebPageDialog(webView: webView, pageURL: committedPageURL, frame: frame, message: prompt, textFieldDefaultText: defaultText ?? "", hasCancelButton: true, completion: completionHandler)
        }
    }
}

/// Web のページが出したダイアログの答えを、WebKit に 1 度だけ返す。
///
/// WebKit は、ダイアログの completionHandler が呼ばれないまま解放されると例外を投げる (WKUIDelegate の completionHandler の決まり)。
/// ボタンを押さずにダイアログが消えた時 (下の画面ごと閉じられた時等) も答えを返すため、`complete(enteredText:)` が呼ばれないまま解放されたら nil (キャンセル) を返す。
/// 解放の時に処理を足すため、クラスにしている。
final class WebPageDialogCompletion {
    /// 答えを受け取る処理 (WebKit の completionHandler に渡す処理)。答えを返した後は nil にする。
    private var completion: (@MainActor (String?) -> Void)?

    /// 答えを受け取る処理 `completion` を持って作る。
    init(completion: @escaping @MainActor (String?) -> Void) {
        self.completion = completion
    }

    /// 答え `enteredText` (OK なら入力欄の文字か空文字、キャンセルなら nil) を返す。2 度目からは何もしない。
    @MainActor
    func complete(enteredText: String?) {
        completion?(enteredText)
        completion = nil
    }

    /// 答えを返さないまま解放された時に、キャンセルとして nil を返す。
    deinit {
        if let completion {
            Task { @MainActor in
                completion(nil)
            }
        }
    }
}

/// 購入画面の Web のページ `webView` が出すダイアログ (`alert()`・`confirm()`・`prompt()`) を、その購入画面の上に重ねて見せる。
///
/// WKWebView はこの扱いが無いと `alert()` を OK、`confirm()`・`prompt()` をキャンセルとして扱い、利用者に見せない (WebKit の SDK のヘッダー `WKUIDelegate.h` の各メソッドの説明「If you do not implement this method, the web view will behave as if the user selected the ... button.」)。
/// 見出しには、どのサイトの文かが分かるようにダイアログを出したフレーム `frame` のドメインを出す (同じヘッダーの「your app should call attention to the fact that a specific website controls the content in this panel」)。
/// フレームのドメインが空 (`about:`・`data:` のページ) の時は、読み込みが確定したページ `pageURL` のドメインかスキームを出す (`pageDomainText(pageURL:)`)。ページの文とドメインは見せるためだけに使い、保存・ログ・計測に載せない (ADR 0005)。
/// `textFieldDefaultText` が nil でない時は、その文字を入れた入力欄を付ける。`hasCancelButton` が true の時はキャンセルのボタンを付ける。
/// 閉じた時に `completion` を 1 度だけ呼び、OK なら入力欄の文字 (入力欄が無い時は空文字)、キャンセル・出せなかった時・ボタンを押さずに消えた時は nil を渡す。
/// `webView` を持つ購入画面が一番上に出ていない時 (ほかのダイアログや画面が上にある時) は出さない。
@MainActor
func presentWebPageDialog(webView: WKWebView, pageURL: URL?, frame: WKFrameInfo, message: String, textFieldDefaultText: String?, hasCancelButton: Bool, completion: @escaping @MainActor (String?) -> Void) {
    let dialogCompletion = WebPageDialogCompletion(completion: completion)
    guard let purchaseScreen = topmostPresentableViewController() as? PurchaseScreenHostingController, webView.isDescendant(of: purchaseScreen.view) else {
        dialogCompletion.complete(enteredText: nil)
        return
    }
    let alertController = UIAlertController(title: frame.securityOrigin.host.isEmpty ? pageURL.map { pageDomainText(pageURL: $0) } : frame.securityOrigin.host, message: message, preferredStyle: .alert)
    if let textFieldDefaultText {
        alertController.addTextField { textField in
            textField.text = textFieldDefaultText
        }
    }
    if hasCancelButton {
        alertController.addAction(UIAlertAction(title: String(localized: "キャンセル"), style: .cancel) { _ in
            dialogCompletion.complete(enteredText: nil)
        })
    }
    alertController.addAction(UIAlertAction(title: String(localized: "OK"), style: .default) { [weak alertController] _ in
        // 入力欄の無い alert・confirm は OK を nil でない値で伝える (nil はキャンセルを表す) ため、空文字を渡す。
        dialogCompletion.complete(enteredText: alertController?.textFields?.first?.text ?? "")
    })
    purchaseScreen.present(alertController, animated: true)
}
