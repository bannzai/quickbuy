import SwiftUI

/// トップページの、検索の前に並べる買い直す物の検索語を `locale` の言語で返す。押すとその語で検索する。
///
/// 日用品・食品のうち、同じ物を定期的に買い直す物として agent が選んだ語 (issue #34。documents/DIRECTION.md「決めたこと」)。
/// 端末の言語の語で出し、その語で検索する (英語の各語でも Catalog が 20 件を返すことを 2026-11-19 に確かめた。issue #54)。
/// 「緑茶」から後の 10 語は issue #102 で足した。2026-11-29 に、アプリと同じ要求で日本語と英語の各語を検索し、英語の「Cat food」は 16 件、ほかは 20 件が返った。
func homeSuggestedSearchQueries(locale: Locale) -> [String] {
    [
        String(localized: LocalizedStringResource("コーヒー豆", locale: locale)),
        String(localized: LocalizedStringResource("紅茶", locale: locale)),
        String(localized: LocalizedStringResource("シャンプー", locale: locale)),
        String(localized: LocalizedStringResource("洗濯洗剤", locale: locale)),
        String(localized: LocalizedStringResource("プロテイン", locale: locale)),
        String(localized: LocalizedStringResource("ドッグフード", locale: locale)),
        String(localized: LocalizedStringResource("緑茶", locale: locale)),
        String(localized: LocalizedStringResource("ミネラルウォーター", locale: locale)),
        String(localized: LocalizedStringResource("米", locale: locale)),
        String(localized: LocalizedStringResource("サプリメント", locale: locale)),
        String(localized: LocalizedStringResource("ボディソープ", locale: locale)),
        String(localized: LocalizedStringResource("歯磨き粉", locale: locale)),
        String(localized: LocalizedStringResource("柔軟剤", locale: locale)),
        String(localized: LocalizedStringResource("食器用洗剤", locale: locale)),
        String(localized: LocalizedStringResource("トイレットペーパー", locale: locale)),
        String(localized: LocalizedStringResource("キャットフード", locale: locale)),
    ]
}

/// 利用者が検索窓に入れて検索した語を、検索語の並びに残す数の上限。
///
/// 決まった語 (`homeSuggestedSearchQueries(locale:)` の 16 語) が、検索した語に押されて並びの奥へ行きすぎないよう、決まった語より少ない 10 にした (agent の判断。実測していない。issue #102)。
let homeSearchedQueriesLimit = 10

/// 検索窓に入れて検索した語 `query` (前後の空白を除いたもの) を、検索した語の並び `searchedQueries` (新しい順) の先頭に入れた並びを返す。
///
/// 同じ語 (文字が完全に同じもの) が既にあれば、2 つにせず先頭へ移す。`homeSearchedQueriesLimit` 個を超えた分は古い方から除く。
func insertingHomeSearchedQuery(query: String, searchedQueries: [String]) -> [String] {
    Array(([query] + searchedQueries.filter { $0 != query }).prefix(homeSearchedQueriesLimit))
}

/// トップページに並べる検索語を返す。検索した語 `searchedQueries` (新しい順) を先に、決まった語 `suggestedQueries` のうち検索した語と同じでないものを後に並べる。
func homeSearchTagQueries(searchedQueries: [String], suggestedQueries: [String]) -> [String] {
    searchedQueries + suggestedQueries.filter { !searchedQueries.contains($0) }
}

/// トップページを開いた時に、検索の前に結果を並べておく決まった検索語。
///
/// 検索語の並び (`homeSuggestedSearchQueries(locale:)`) の先頭の語。人気の順を返す API が無いため、見出しは「人気の商品」でなく、この語の検索の結果だと分かる言葉にする (issue #34)。
let homeFeaturedSearchQuery = homeSuggestedSearchQueries(locale: appTextLocale)[0]

/// トップページ。検索窓・買い直す物の検索語・画像つきの商品の並びを見せ、商品の「お気に入り追加」から追加の画面を開く。
///
/// 検索の前は `homeFeaturedSearchQuery` の検索の結果を並べる。商品の名前・画像・価格は画面に出すだけで保存しない。
/// 価格を取得してから `shopifyCatalogPriceCacheSeconds` 秒たった結果は、画面が出た時に取り直す (Shopify の「Caching limits」)。
struct HomeView: View {
    /// お気に入りの保存先のファイルの URL。
    let favoritesFileURL: URL

    /// アプリが前面にあるか。前面に戻った時に、古くなった価格を取り直すために見る。
    @Environment(\.scenePhase) private var scenePhase
    /// 検索窓の文字列。
    @State private var searchText = ""
    /// 検索窓に入れて検索した語 (新しい順)。端末には保存せず、アプリを終えると消える (プライバシーポリシーの「本サービスは検索した語を端末に保存しません」。issue #102)。
    @State private var searchedQueries: [String] = []
    /// 並べている商品の検索語。
    @State private var shownQuery = homeFeaturedSearchQuery
    /// 並べている商品と、取得した時刻。まだ取得していない時と取得できなかった時は nil。
    @State private var searchResult: (products: [ShopifyCatalogProduct], fetchedAt: Date)?
    /// 検索している間は true。
    @State private var isSearching = false
    /// 最後に始めた検索の識別子。結果を受けた時に、この値と違う (後から別の検索を始めた) 検索の結果は捨てる。
    @State private var latestSearchID = UUID()
    /// 検索できなかった理由の文言。出していない時は nil。
    @State private var errorMessage: String?
    /// 追加の画面を開いている商品と店のドメイン。開いていない時は nil。
    @State private var addingProduct: SelectedProduct?
    /// 商品の詳細ページを開いている商品と、その商品を含む検索の結果を取得した時刻。開いていない時は nil。
    @State private var detailProduct: (selectedProduct: SelectedProduct, searchFetchedAt: Date)?

    /// 利用者が押した商品 (追加の画面か商品の詳細ページを開く)。
    struct SelectedProduct: Identifiable {
        /// 検索の結果の商品。
        let product: ShopifyCatalogProduct
        /// 店のドメイン。
        let shopDomain: String

        /// 商品の ID と店のドメイン (同じ商品を別の店が売る時に別の画面として扱うため)。
        var id: String { "\(shopDomain) \(product.id)" }
    }

    /// 検索窓・案内・検索語・商品の並び。
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if searchText.isEmpty && shownQuery == homeFeaturedSearchQuery {
                        guideBanner
                    }
                    suggestedQueries
                    results
                }
                .padding(16)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Quick Buy")
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "商品を検索")
            .onSubmit(of: .search) {
                // 検索語の並びの語を押した時・取り直し・「もう一度検索する」では並びを入れ替えないため、検索窓から検索した時だけ足す。
                if let trimmedQuery = shopifyCatalogSearchQuery(text: searchText) {
                    searchedQueries = insertingHomeSearchedQuery(query: trimmedQuery, searchedQueries: searchedQueries)
                }
                search(query: searchText)
            }
            .navigationDestination(isPresented: Binding(get: { detailProduct != nil }, set: { if !$0 { detailProduct = nil } })) {
                if let detailProduct {
                    CatalogProductDetailView(
                        searchedProduct: detailProduct.selectedProduct.product,
                        shopDomain: detailProduct.selectedProduct.shopDomain,
                        searchFetchedAt: detailProduct.searchFetchedAt,
                        urlSession: .shared
                    ) {
                        addingProduct = detailProduct.selectedProduct
                    }
                }
            }
        }
        .tint(quickBuyAccentColor)
        .onAppear(perform: refreshIfPriceExpired)
        .onChange(of: scenePhase) { _, newScenePhase in
            if newScenePhase == .active {
                refreshIfPriceExpired()
            }
        }
        // 画面を開いたまま (追加の画面を重ねている間を含む) 価格を出してよい時間を過ぎたら、同じ検索語で取り直す。
        .task(id: searchResult?.fetchedAt) {
            guard let fetchedAt = searchResult?.fetchedAt else {
                return
            }
            try? await Task.sleep(for: .seconds(shopifyCatalogPriceRemainingSeconds(fetchedAt: fetchedAt, now: .now)))
            if !Task.isCancelled {
                refreshIfPriceExpired()
            }
        }
        // 足したお気に入りの読み直しと通知の許可の説明は、お気に入りのタブを開いた時に一覧の画面が行う。
        .sheet(item: $addingProduct) { addingProduct in
            CatalogAddFavoriteView(
                searchedProduct: addingProduct.product,
                shopDomain: addingProduct.shopDomain,
                favoritesFileURL: favoritesFileURL,
                urlSession: .shared
            ) {
                self.addingProduct = nil
            }
        }
    }

    /// アプリの使い方を 2 行で伝える案内。
    private var guideBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("いつもの商品を探さずに買い直す")
                .font(.headline)
            Text("お気に入りに入れるとホーム画面のウィジェットから買い直せます")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.85))
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(quickBuyAccentColor, in: RoundedRectangle(cornerRadius: 16))
    }

    /// 検索した語と買い直す物の検索語の並び。押すとその語で検索する。
    private var suggestedQueries: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("買い直す物から探す")
                .font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(homeSearchTagQueries(searchedQueries: searchedQueries, suggestedQueries: homeSuggestedSearchQueries(locale: appTextLocale)), id: \.self) { query in
                        Button(query) {
                            searchText = query
                            search(query: query)
                        }
                        .font(.subheadline.weight(.bold))
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                    }
                }
            }
        }
    }

    /// 検索の結果の見出しと商品の 2 列の並び。検索している間・失敗した時・0 件の時はその旨。
    @ViewBuilder private var results: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("「\(shownQuery)」の検索結果")
                .font(.headline)
            if let errorMessage {
                VStack(alignment: .leading, spacing: 8) {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                    Text("お気に入りの + から商品ページの URL を入れても追加できます")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("もう一度検索する") {
                        search(query: shownQuery)
                    }
                }
            } else if let searchResult {
                if searchResult.products.isEmpty {
                    Text("商品が見つかりませんでした")
                        .foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(Array(searchResult.products.enumerated()), id: \.offset) { _, product in
                            if let variant = product.variants.first, let shopDomain = shopifyCatalogShopDomain(variant: variant) {
                                productCard(product: product, variant: variant, shopDomain: shopDomain, searchFetchedAt: searchResult.fetchedAt)
                            }
                        }
                    }
                }
            }
            if isSearching {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// 商品 1 件のカード。画像・店のドメイン・名前・価格と「お気に入り追加」のボタン。
    /// 「お気に入り追加」より上を押すと、商品の詳細ページを開く (`searchFetchedAt` は、この商品を含む検索の結果を取得した時刻)。
    private func productCard(product: ShopifyCatalogProduct, variant: ShopifyCatalogVariant, shopDomain: String, searchFetchedAt: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                detailProduct = (SelectedProduct(product: product, shopDomain: shopDomain), searchFetchedAt)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Color(uiColor: .quaternarySystemFill)
                        .aspectRatio(1, contentMode: .fit)
                        .overlay {
                            if let imageURL = shopifyCatalogImageURL(product: product, shopDomain: shopDomain) {
                                CatalogProductImage(imageURL: imageURL, contentMode: .fill)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    Text(shopDomain)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(product.title)
                        .font(.subheadline.weight(.bold))
                        .lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                    if let price = variant.price {
                        Text(shopifyCatalogPriceText(money: price))
                            .font(.subheadline)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("openProductDetail")
            Button {
                addingProduct = SelectedProduct(product: product, shopDomain: shopDomain)
            } label: {
                Text("お気に入り追加")
                    .font(.footnote.weight(.bold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("addFavoriteFromSearch")
        }
        .padding(10)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    /// 並べている結果の価格を取得してから `shopifyCatalogPriceCacheSeconds` 秒たっていれば、同じ検索語で取り直す。まだ取得していなければ取得する。
    private func refreshIfPriceExpired() {
        if shouldRefreshShopifyCatalogSearch(fetchedAt: searchResult?.fetchedAt, isSearching: isSearching, isShowingError: errorMessage != nil, now: .now) {
            search(query: shownQuery)
        }
    }

    /// 検索語 (前後の空白と改行は除く) で Global Catalog を検索し、結果を並べる。空の検索語では何もしない。
    /// 検索できなかった時は、前の結果を消して理由を出す (古い価格を残さないため)。
    private func search(query: String) {
        guard let trimmedQuery = shopifyCatalogSearchQuery(text: query) else {
            return
        }
        let searchID = UUID()
        latestSearchID = searchID
        shownQuery = trimmedQuery
        isSearching = true
        errorMessage = nil
        searchResult = nil
        Task {
            do {
                try await applySearchResult(
                    searchID: searchID,
                    products: searchShopifyCatalog(query: trimmedQuery, endpointURL: shopifyGlobalCatalogEndpointURL, urlSession: .shared)
                )
            } catch {
                guard latestSearchID == searchID else {
                    return
                }
                // `searchShopifyCatalog` が投げるのは `ShopifyCatalogError` だけ。それ以外が来た時は失敗の扱いにする。
                errorMessage = shopifyCatalogErrorMessage(error: error as? ShopifyCatalogError ?? .failed, locale: appTextLocale)
            }
            if latestSearchID == searchID {
                isSearching = false
            }
        }
    }

    /// 検索 `searchID` の結果 `products` を、今の時刻で取得したものとして並べる。
    /// 結果を待つ間に検索し直した時 (同じ語を含む) は、前の検索の結果で上書きしない。
    private func applySearchResult(searchID: UUID, products: [ShopifyCatalogProduct]) {
        if latestSearchID == searchID {
            searchResult = (products, .now)
        }
    }
}

/// 検索の結果の商品の画像。読み込めない間は何も出さない (下地の色が見える)。
///
/// 画像は画面に出すだけで保存しない。読み込みは、転送先を確かめる `productImageURLSession` で行う。
struct CatalogProductImage: View {
    /// 画像の URL (`shopifyCatalogImageURL(product:shopDomain:)` か `shopifyCatalogImageURLs(product:shopDomain:)` を通ったもの)。
    let imageURL: URL
    /// 枠への収め方。`.fill` は枠いっぱいに切り抜き (一覧のカード)、`.fit` は画像の全体を枠の中に収める (商品の詳細ページ)。
    let contentMode: ContentMode

    /// 読み込んだ画像。読み込む前と読み込めなかった時は nil。
    @State private var image: UIImage?

    /// `contentMode` で枠に収めた画像。
    var body: some View {
        // 読み込む前は中身が空で、空の `Group` には `task` が動かないため、透明な下地に重ねる。
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                }
            }
            .task(id: imageURL) {
                image = await loadProductImage(url: imageURL, urlSession: productImageURLSession)
            }
    }
}
