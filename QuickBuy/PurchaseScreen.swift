import SwiftUI
import WebKit

/// Shopify の店の購入画面 (決済の画面) で、支払いを終えた後のページ (サンクスページ) の URL なら true を返す。アプリの中の購入画面 (`PurchaseScreenView`) が、画面の URL が変わるたびに呼ぶ。
///
/// 見るのは URL のパスだけで、ホスト・クエリ・ページの中身は見ない (店の独自ドメインと myshopify.com のドメインの間で移ることがあるため、ホストは条件にしない。`Shared/ShopifyCartAdd.swift` の document コメント)。
/// パスの区切りの中に `checkouts` (または `checkout`) があり、`thank-you` か `thank_you` がある時に true。商品のハンドルが `thank-you` の商品ページ (`/products/thank-you`) のように、決済の区切りが無いパスは false。
///
/// 形の出典: Shopify はサンクスページの URL の形を公式の文書で約束していない。Shopify のコミュニティの回答 (2026-12-19 に検索) では、
/// `https://{店のドメイン}/checkouts/cn/{購入ごとに変わる値}/thank_you` の形 (https://community.shopify.com/t/url/363378 ) と、
/// `thank-you` の形もあること (https://community.shopify.com/t/thank-you-page-url/394737 ) が書かれている。
/// 未確認: 本物の購入で支払いを終えた時の URL はまだ見ていない (agent は支払いができないため。TestFlight で owner が確かめる。https://github.com/bannzai/quickbuy/issues/95 )。
func isShopifyCheckoutCompletedURL(url: URL) -> Bool {
    let pathComponents = url.pathComponents.map { $0.lowercased() }
    return !Set(pathComponents).isDisjoint(with: ["checkouts", "checkout"]) && !Set(pathComponents).isDisjoint(with: ["thank-you", "thank_you"])
}

/// アプリの中の購入画面の URL が `url` に変わった時に呼び、支払いを終えたページ (`isShopifyCheckoutCompletedURL(url:)`) なら、識別子が `favoriteID` のお気に入りを `now` に購入したこととして保存して true を返す。
///
/// 支払いを終えたページでない時は何も保存せずに false を返す。URL は保存もログへの出力もしない (保存するのは日時だけ。documents/adr/0003)。
/// その識別子のお気に入りが保存されていない時は `FavoriteStoreError.favoriteNotFound` を投げる。
func recordFavoritePurchaseIfCheckoutCompleted(url: URL, favoriteID: UUID, now: Date, fileURL: URL) throws -> Bool {
    guard isShopifyCheckoutCompletedURL(url: url) else {
        return false
    }
    try recordFavoritePurchase(id: favoriteID, now: now, fileURL: fileURL)
    return true
}

/// アプリの中で開く、Shopify の店の購入画面。保存済みのお気に入りから組み立てた URL (`openingURL(favorite:)`) を開き、支払いの操作は利用者が店の画面で行う。
///
/// 画面の URL が支払いを終えたページに変わった時に、そのお気に入りの最後に購入した日時を保存する (1 回開いた間に 1 度だけ)。
/// ページの中身は読まず、スクリプトも差し込まない (documents/adr/0003)。上のバーに、閉じるボタンと、同じお気に入りの購入画面を外のブラウザで開き直すボタンを置く。
struct PurchaseScreenView: View {
    /// 開くお気に入り (開いた時点の保存済みの値)。
    let favorite: Favorite
    /// お気に入りの保存先のファイルの URL。最後に購入した日時を書く。
    let favoritesFileURL: URL

    /// 外のブラウザ (既定のブラウザ) で開き直す処理。
    @Environment(\.openURL) private var openURL
    /// この画面を閉じる処理。
    @Environment(\.dismiss) private var dismiss
    /// この画面を開いている間に、最後に購入した日時を保存したら true。同じ画面で支払いを終えたページを読み直しても日時を書き直さない。
    @State private var isPurchaseRecorded = false

    /// 店の購入画面と、閉じる・外のブラウザで開くボタン。
    var body: some View {
        NavigationStack {
            Group {
                if let favoriteOpeningURL = openingURL(favorite: favorite) {
                    PurchaseWebView(initialURL: favoriteOpeningURL) { pageURL in
                        guard !isPurchaseRecorded else {
                            return
                        }
                        // 保存に失敗しても、支払いは店の側で終わっているため画面は止めない。最後に購入した日が付かないだけにする。
                        isPurchaseRecorded = (try? recordFavoritePurchaseIfCheckoutCompleted(url: pageURL, favoriteID: favorite.id, now: .now, fileURL: favoritesFileURL)) ?? false
                    }
                    .ignoresSafeArea(edges: .bottom)
                }
            }
            .navigationTitle(shopDomainText(favorite: favorite))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("閉じる") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if let favoriteOpeningURL = openingURL(favorite: favorite) {
                        // 開き直すのは保存済みのお気に入りから組み立て直した URL で、表示中のページの URL (決済の識別子を含むことがある) は外へ渡さない。
                        Button {
                            dismiss()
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

/// 購入画面の Web のページを出す WKWebView。最初に `initialURL` を開き、画面の URL が変わるたびに `onURLChange` を呼ぶ。
///
/// 決済の画面はページを読み込み直さずに URL だけを書き換えることがあるため、読み込みの通知ではなく WKWebView の `url` の変化を見る。
/// cookie とカートは既定の (永続する) 保存先に置き、続けて開いた時に前に足した物が残るようにする。
struct PurchaseWebView: UIViewRepresentable {
    /// 最初に開く URL (保存済みのお気に入りから組み立てた購入画面の URL)。
    let initialURL: URL
    /// 画面の URL が変わった時に、変わった後の URL を受け取る処理。
    let onURLChange: (URL) -> Void

    /// 画面の URL の監視と、Web のページからの画面遷移の扱いを持つ `Coordinator` を作る。
    func makeCoordinator() -> Coordinator {
        Coordinator(onURLChange: onURLChange)
    }

    /// `initialURL` を読み込み始めた WKWebView を返す。
    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        context.coordinator.urlObservation = webView.observe(\.url, options: [.new]) { observedWebView, _ in
            if let pageURL = observedWebView.url {
                context.coordinator.onURLChange(pageURL)
            }
        }
        webView.load(URLRequest(url: initialURL))
        return webView
    }

    /// 画面の URL が変わった時の処理を、最新の `onURLChange` に差し替える。
    func updateUIView(_: WKWebView, context: Context) {
        context.coordinator.onURLChange = onURLChange
    }

    /// WKWebView の URL の監視と、Web のページからの画面遷移の扱い。
    ///
    /// WKWebView の delegate (`WKNavigationDelegate`・`WKUIDelegate`) が NSObject のクラスのオブジェクトを求めるため、クラスにしている。
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        /// 画面の URL が変わった時に呼ぶ処理。
        var onURLChange: (URL) -> Void
        /// WKWebView の `url` の監視。持っている間だけ監視が続く。
        var urlObservation: NSKeyValueObservation?

        // NSObject を継承したクラスのため、メンバーごとの初期化子が作られず、手で書いている。
        /// 画面の URL が変わった時に呼ぶ処理を受け取って作る。
        init(onURLChange: @escaping (URL) -> Void) {
            self.onURLChange = onURLChange
        }

        /// Web のページ (http・https・about・blob・data) の遷移だけをこの画面で開き、それ以外のスキーム (他のアプリを開く URL・電話・メール等) の遷移は開かない。
        func webView(_: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            decisionHandler(["http", "https", "about", "blob", "data"].contains(navigationAction.request.url?.scheme?.lowercased() ?? "") ? .allow : .cancel)
        }

        /// 新しいウィンドウで開くリンク (`target="_blank"`) を、同じ画面で開く。
        func webView(_ webView: WKWebView, createWebViewWith _: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures _: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
            }
            return nil
        }
    }
}
