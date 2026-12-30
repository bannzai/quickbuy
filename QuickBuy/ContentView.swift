import SwiftUI
import UserNotifications
import WidgetKit

/// アプリの最初の画面。お気に入りの保存先を開ければトップページ (検索) とお気に入りの一覧のタブを、開けなければその旨を表示する。
struct ContentView: View {
    /// 通知のタップを受け取るオブジェクト。通知のタップが求めたタブを読む。
    @ObservedObject var reminderNotificationDelegate: ReminderNotificationDelegate
    /// 出しているタブ。開いた時はトップページで、ウィジェットのタップで開いた時と、通知のタップで開く URL が無かった時はお気に入りの一覧にする。
    @State private var selectedTab = AppTab.home
    /// アプリの外のブラウザ (既定のブラウザ) で開く処理。Amazon のカートに入れる画面を開く。
    @Environment(\.openURL) private var openURL
    /// アプリが前面にあるか。前面に来た時の処理を、出しているタブに関わらず行うために見る。
    @Environment(\.scenePhase) private var scenePhase
    /// 前面に来た時のリマインドの予約の復元 (日数の数え直しを保存に書く) を終えた時刻。まだ終えていない時は nil。
    @State private var remindersRestoredAt: Date?
    /// オンボーディングを出している間は true。この端末で終えた記録が無い時だけ、開いた時に出す。
    @State private var isOnboardingPresented = !isOnboardingCompleted(userDefaults: .standard)
    /// アプリの中の購入画面を出している間は true。出している間はお気に入りの一覧が通知の許可の説明の画面を出さない。
    @State private var isPurchaseScreenPresented = false
    /// 購入画面の求めの識別子。購入画面を出すのを待っている間に後から別の購入画面か Amazon のカートに入れる画面が求められたら、前の求めでは出さないために見る。
    @State private var purchaseScreenRequests = PurchaseScreenRequests()
    /// アプリの中の購入画面を最後に閉じた時刻。お気に入りの一覧が、購入画面で保存した最後に購入した日時を読み直すために見る。閉じたことが無い時は nil。
    @State private var purchaseScreenDismissedAt: Date?

    /// トップページとお気に入りの一覧のタブ、または保存先を開けないことの表示。
    var body: some View {
        if let favoritesFileURL = sharedFavoritesFileURL() {
            TabView(selection: $selectedTab) {
                // `Tab` は iOS 18 からのため、iOS 17 でも使える `tabItem` で並べる。
                HomeView(favoritesFileURL: favoritesFileURL)
                    .tabItem {
                        Label("ホーム", systemImage: "magnifyingglass")
                    }
                    .tag(AppTab.home)
                FavoritesListView(
                    favoritesFileURL: favoritesFileURL,
                    remindersRestoredAt: remindersRestoredAt,
                    isOnboardingPresented: isOnboardingPresented,
                    isPurchaseScreenPresented: isPurchaseScreenPresented,
                    purchaseScreenDismissedAt: purchaseScreenDismissedAt
                ) { openedFavorite in
                    openFavorite(favorite: openedFavorite, favoritesFileURL: favoritesFileURL)
                }
                    .tabItem {
                        Label("お気に入り", systemImage: "star")
                    }
                    .tag(AppTab.favorites)
            }
            .tint(quickBuyAccentColor)
            .fullScreenCover(isPresented: $isOnboardingPresented) {
                OnboardingView(userDefaults: .standard) {
                    isOnboardingPresented = false
                }
            }
            .onOpenURL { openedURL in
                if let openedTab = appTab(openedURL: openedURL) {
                    selectedTab = openedTab
                }
            }
            // 通知のタップの求め (タブと購入画面) は、通知のタップでアプリが起動した時は画面ができる前に届いていることがあるため、画面が出た時にも読む。
            .onChange(of: reminderNotificationDelegate.appTabRequestedByNotificationTap, initial: true) { _, requestedAppTab in
                if let requestedAppTab {
                    selectedTab = requestedAppTab
                    reminderNotificationDelegate.appTabRequestedByNotificationTap = nil
                }
            }
            .onChange(of: reminderNotificationDelegate.favoriteIDOfPurchaseScreenRequestedByNotificationTap, initial: true) { _, requestedFavoriteID in
                guard let requestedFavoriteID else {
                    return
                }
                reminderNotificationDelegate.favoriteIDOfPurchaseScreenRequestedByNotificationTap = nil
                guard let requestedFavorite = favoriteOfPurchaseScreen(favoriteID: requestedFavoriteID, fileURL: favoritesFileURL) else {
                    return
                }
                openFavorite(favorite: requestedFavorite, favoritesFileURL: favoritesFileURL)
            }
            // 選んでいないタブの task は動かないため、前面に来た時にどのタブでも行う処理はタブの外に置く。
            // 通知が許可されているのに予約の無いリマインド (通知を拒否していた間に保存したもの) を予約し、
            // ウィジェットは通知の許可の状態で「カートイン」を出すかを変えるため、設定アプリで許可を変えて戻った時に表示を更新する。
            // お気に入りを持っている記録 (favorites_held) とウィジェットを置いている記録 (widget_placed) も、どのタブにいても前面に来た時に取る。
            .task(id: scenePhase) {
                guard scenePhase == .active else {
                    return
                }
                await restoreMissingReminderNotifications(fileURL: favoritesFileURL, center: UNUserNotificationCenter.current(), now: .now)
                remindersRestoredAt = .now
                WidgetCenter.shared.reloadTimelines(ofKind: favoritesWidgetKind)
                recordFavoritesHeld(fileURL: favoritesFileURL, recordAnalyticsEvent: recordAnalyticsEventToFirebase(event:))
                recordWidgetPlacement(recordAnalyticsEvent: recordAnalyticsEventToFirebase(event:))
            }
        } else {
            FavoritesStoreUnavailableView()
        }
    }

    /// お気に入り `favorite` を開く。Amazon のカートに入れる画面はアプリの外 (`externalBrowserURL(favorite:)`)、Shopify の店の購入画面はアプリの中 (`openPurchaseScreen`) で開く。
    private func openFavorite(favorite: Favorite, favoritesFileURL: URL) {
        routeFavoriteOpening(
            favorite: favorite,
            purchaseScreenRequests: &purchaseScreenRequests,
            openInExternalBrowser: { openURL($0) },
            openPurchaseScreen: { openPurchaseScreen(favorite: favorite, favoritesFileURL: favoritesFileURL, purchaseScreenRequestID: $0) }
        )
    }

    /// お気に入り `favorite` のアプリの中の購入画面を、一番上に出ている画面の上に出す (`presentPurchaseScreen`)。閉じた時に、お気に入りの一覧へ最後に購入した日時を読み直させる。
    /// 出すのを待っている間に `purchaseScreenRequestID` が最新の求めでなくなったら (`openFavorite` で別のお気に入りを開いたら)、購入画面は出さない。
    private func openPurchaseScreen(favorite: Favorite, favoritesFileURL: URL, purchaseScreenRequestID: UUID) {
        Task {
            // 出せなかった時 (false) に購入画面が既に出ていることがあるため、false にするのは購入画面を閉じた時だけにする。
            if await presentPurchaseScreen(favorite: favorite, favoritesFileURL: favoritesFileURL, isLatestRequest: {
                purchaseScreenRequests.isLatest(requestID: purchaseScreenRequestID)
            }, onDismiss: {
                isPurchaseScreenPresented = false
                purchaseScreenDismissedAt = .now
            }) {
                isPurchaseScreenPresented = true
            }
        }
    }
}

/// お気に入り `favorite` を開く先を選んで、渡された処理を呼ぶ。
///
/// アプリの外で開くお気に入り (`externalBrowserURL(favorite:)` が URL を返す Amazon の商品) では `openInExternalBrowser` だけを、それ以外では `openPurchaseScreen` だけを、新しい求めの識別子を渡して呼ぶ。
/// どちらでも先に `purchaseScreenRequests` の新しい求めを始め、出すのを待っている前の購入画面を最新の求めでなくする。前の購入画面が後から出て、後に求めた画面と重ならないようにするため。
func routeFavoriteOpening(
    favorite: Favorite,
    purchaseScreenRequests: inout PurchaseScreenRequests,
    openInExternalBrowser: (URL) -> Void,
    openPurchaseScreen: (UUID) -> Void
) {
    let purchaseScreenRequestID = purchaseScreenRequests.beginRequest()
    guard let favoriteExternalBrowserURL = externalBrowserURL(favorite: favorite) else {
        openPurchaseScreen(purchaseScreenRequestID)
        return
    }
    openInExternalBrowser(favoriteExternalBrowserURL)
}

/// お気に入りの一覧の上に、通知の許可の説明の画面と同時には表示できない画面 (編集・追加・設定の画面、オンボーディング、アプリの中の購入画面) が出ているかを返す。
func isScreenCoveringFavoritesList(isEditingFavorite: Bool, isAddingFavorite: Bool, isSettingsPresented: Bool, isOnboardingPresented: Bool, isPurchaseScreenPresented: Bool) -> Bool {
    isEditingFavorite || isAddingFavorite || isSettingsPresented || isOnboardingPresented || isPurchaseScreenPresented
}

/// お気に入りの一覧の画面。保存した並びで表示し、「カートイン」(Amazon の商品は「Amazon で開く」) で開くかの確認を出して、確認の「開く」で店の購入画面をアプリの中で (Amazon のカートに入れる画面はアプリの外で) 開く。
/// 追加・名前と個数の変更・並べ替え・削除・設定画面の入口を持つ。
struct FavoritesListView: View {
    /// お気に入りの保存先のファイルの URL。
    let favoritesFileURL: URL
    /// `ContentView` が前面に来た時のリマインドの予約の復元を終えた時刻。変わった時に、数え直した「次の知らせは N 日後」を読み直す。
    let remindersRestoredAt: Date?
    /// `ContentView` がオンボーディングを出している間は true。出している間は通知の許可の説明の画面を出さず、閉じた時に出す。
    let isOnboardingPresented: Bool
    /// `ContentView` がアプリの中の購入画面を出している間は true。出している間は通知の許可の説明の画面を出さず、購入画面を閉じた時に出す。
    let isPurchaseScreenPresented: Bool
    /// アプリの中の購入画面を最後に閉じた時刻 (`ContentView` が持つ)。変わった時に、購入画面で保存した最後に購入した日時を読み直す。
    let purchaseScreenDismissedAt: Date?
    /// 確認の「開く」を押した時に、開くお気に入り (保存済みの値) を渡して開く処理。Shopify の店の購入画面はアプリの中、Amazon のカートに入れる画面はアプリの外で開く。
    let openFavorite: (Favorite) -> Void

    /// アプリが前面にあるか。共有メニューの拡張で足したお気に入りを、アプリへ戻った時に読み直すために見る。
    @Environment(\.scenePhase) private var scenePhase
    /// 表示しているお気に入りの並び (保存先から読んだもの)。
    @State private var favorites: [Favorite] = []
    /// 保存先のファイルを読めなかった時は true。
    @State private var isLoadFailed = false
    /// 保存に失敗したことを知らせる表示を出している間は true。
    @State private var isSaveFailed = false
    /// 編集の画面で開いているお気に入り (開いた時点の保存済みの値)。開いていない時は nil。
    @State private var editingFavorite: Favorite?
    /// お気に入りの追加の画面を出している間は true。
    @State private var isAddingFavorite = false
    /// 設定画面を出している間は true。
    @State private var isSettingsPresented = false
    /// 「カートイン」を押して出している確認が指すお気に入りの識別子と、確認を出した (同じ行で押し直した時は出し直した) 時刻。出していない時は nil。
    /// 持つのは識別子だけで、購入画面の URL は「開く」を押した時に保存済みのお気に入りから組み立てる (documents/adr/0003)。
    @State private var cartInConfirmation: (favoriteID: UUID, shownAt: Date)?
    /// 通知の許可の説明の画面を出している間は true。
    @State private var isNotificationPermissionExplanationSheetPresented = false

    /// 一覧と、追加・編集・設定の画面への入口。
    var body: some View {
        NavigationStack {
            content
                .navigationTitle("お気に入り")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            isSettingsPresented = true
                        } label: {
                            Label("設定", systemImage: "gearshape")
                        }
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        EditButton()
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            isAddingFavorite = true
                        } label: {
                            Label("お気に入りを追加", systemImage: "plus")
                        }
                    }
                }
        }
        .tint(quickBuyAccentColor)
        // トップページの検索から足したお気に入りを、このタブを開いた時に読み直し、最初のお気に入りなら通知の許可の説明を出す。
        .onAppear(perform: reloadAndPresentNotificationPermissionExplanationIfNeeded)
        .task(id: cartInConfirmation?.shownAt) {
            guard let waitingShownAt = cartInConfirmation?.shownAt else {
                return
            }
            do {
                try await Task.sleep(for: .seconds(cartInConfirmationSeconds))
            } catch {
                // 別の行の「カートイン」か「開く」で、この確認の待ちが取り消された。
                return
            }
            // 取り消しは待ちの後の処理を止めないため、待っている間に押し直されて出し直した確認は消さない。
            if cartInConfirmation?.shownAt == waitingShownAt {
                cartInConfirmation = nil
            }
        }
        // リマインドの予約とウィジェットの更新は、どのタブでも行うため ContentView が前面に来た時に行う。
        // この一覧のタブを出している間に前面に来た時は、共有メニューから足したお気に入りを読み直し、
        // 共有メニューの拡張の中で最初のお気に入りを保存した時は説明の画面を出す (別のタブにいた時は、このタブを開いた時の `onAppear` で行う)。
        .task(id: scenePhase) {
            guard scenePhase == .active else {
                return
            }
            reload()
            await presentNotificationPermissionExplanationIfNeeded()
        }
        // 復元はタブの外の別の task で行い、上の読み直しより後に保存に書くことがあるため、終えた時にもう一度読み直す。
        .onChange(of: remindersRestoredAt) {
            reload()
        }
        .onChange(of: purchaseScreenDismissedAt) {
            reloadAndPresentNotificationPermissionExplanationIfNeeded()
        }
        // ウィジェットや通知のタップでオンボーディングの下でこのタブが開いた時は説明の画面を出さずにおき、オンボーディングを閉じた時に出す。
        .onChange(of: isOnboardingPresented) {
            Task {
                await presentNotificationPermissionExplanationIfNeeded()
            }
        }
        .sheet(item: $editingFavorite, onDismiss: reload) { favorite in
            EditFavoriteView(favorite: favorite, favoritesFileURL: favoritesFileURL) {
                editingFavorite = nil
            }
        }
        .sheet(isPresented: $isAddingFavorite, onDismiss: reloadAndPresentNotificationPermissionExplanationIfNeeded) {
            AddFavoriteView(
                initialText: "",
                favoritesFileURL: favoritesFileURL,
                urlSession: .shared,
                finishAddition: {
                    try finishFavoriteAddition(choice: $0, favorites: $1, fileURL: $2, recordAnalyticsEvent: recordAnalyticsEventToFirebase(event:))
                },
                onFinish: { isAddingFavorite = false }
            )
        }
        // 設定画面の先の開発者メニュー (DEBUG ビルドだけ) でお気に入りを入れた時にも、追加の画面と同じく説明の画面を出す。
        .sheet(isPresented: $isSettingsPresented, onDismiss: reloadAndPresentNotificationPermissionExplanationIfNeeded) {
            SettingsView(favoritesFileURL: favoritesFileURL) {
                isSettingsPresented = false
            }
        }
        .fullScreenCover(isPresented: $isNotificationPermissionExplanationSheetPresented) {
            NotificationPermissionExplanationView(userDefaults: .standard) {
                isNotificationPermissionExplanationSheetPresented = false
            }
        }
        .alert("保存できませんでした", isPresented: $isSaveFailed) {}
    }

    /// お気に入りの並び。読めなかった時と 1 件も無い時は、その旨の表示。
    @ViewBuilder private var content: some View {
        if isLoadFailed {
            ContentUnavailableView("お気に入りを読み込めません", systemImage: "exclamationmark.triangle")
        } else if favorites.isEmpty {
            ContentUnavailableView(
                "お気に入りはまだありません",
                systemImage: "cart",
                description: Text("右上の + から商品ページの URL を入れると\nここに並びます")
            )
        } else {
            List {
                Section {
                    ForEach(favorites) { favorite in
                        row(favorite: favorite)
                            .listRowSeparator(.hidden)
                            .listRowBackground(
                                RoundedRectangle(cornerRadius: 14)
                                    .fill(Color(.secondarySystemGroupedBackground))
                                    .padding(.vertical, 5)
                                    .padding(.horizontal, 16)
                            )
                            .listRowInsets(EdgeInsets(top: 17, leading: 28, bottom: 17, trailing: 28))
                    }
                    .onMove { sourceIndexes, destinationOffset in
                        // 一覧のドラッグで動かせるのは 1 行ずつなので、渡される位置は 1 つ。
                        guard let sourceIndex = sourceIndexes.first else {
                            return
                        }
                        save {
                            try moveFavorite(
                                id: favorites[sourceIndex].id,
                                destinationIndex: destinationIndexAfterMove(sourceIndex: sourceIndex, destinationOffset: destinationOffset),
                                fileURL: favoritesFileURL
                            )
                        }
                    }
                    .onDelete { deletedIndexes in
                        save {
                            try deleteFavorites(indexes: deletedIndexes, favorites: favorites, fileURL: favoritesFileURL)
                        }
                    }
                } footer: {
                    Text("「カートイン」の後に「開く」を押すと店の購入画面が開きます\nAmazon の商品は Amazon のカートに入れる画面が開きます\n支払いの確定は店の画面で行います")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        // `.plain` の `footer` には既定で白 (`systemBackground`) の背景が付き、`scrollContentBackground(.hidden)` では消えない (iOS 18.5・26.5・27.0 の simulator で実測)。
                        .listRowBackground(Color(.systemGroupedBackground))
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color(.systemGroupedBackground))
            .safeAreaInset(edge: .bottom) {
                cartInConfirmationView
            }
            .animation(.default, value: cartInConfirmation?.shownAt)
        }
    }

    /// 「カートイン」(Amazon の商品は「Amazon で開く」) を押した後に画面の下に出す確認。「開く」を押すと、確認が指すお気に入りの購入画面 (Amazon の商品はカートに入れる画面) を開く。
    /// 確認が指すお気に入りが保存先から消えた時と、開く URL を組み立てられなくなった時は出さない。
    @ViewBuilder private var cartInConfirmationView: some View {
        if let confirmingFavorite = cartInConfirmationFavorite(confirmation: cartInConfirmation, favorites: favorites, now: .now) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(cartInConfirmationTitle(favorite: confirmingFavorite, locale: appTextLocale))
                        .font(.subheadline.weight(.heavy))
                    Text(cartInConfirmationText(favorite: confirmingFavorite, locale: appTextLocale))
                        .font(.caption)
                        .foregroundStyle(cartInConfirmationSecondaryTextColor)
                }
                Spacer(minLength: 0)
                Button {
                    cartInConfirmation = nil
                    save {
                        if try openingURL(
                            favoriteID: confirmingFavorite.id,
                            entryPoint: .favoritesList,
                            now: .now,
                            fileURL: favoritesFileURL,
                            recordAnalyticsEvent: recordAnalyticsEventToFirebase(event:)
                        ) != nil {
                            openFavorite(confirmingFavorite)
                        }
                    }
                } label: {
                    Text("開く")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(cartInConfirmationBackgroundColor)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(.white, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(.white)
            .padding(14)
            .background(cartInConfirmationBackgroundColor, in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// お気に入り 1 件の行。名前の側を押すと編集の画面が開き、「カートイン」(Amazon の商品は「Amazon で開く」) を押すと開くかの確認が出る (まだ開かない)。
    private func row(favorite: Favorite) -> some View {
        HStack(spacing: 12) {
            Button {
                editingFavorite = favorite
            } label: {
                HStack(spacing: 12) {
                    FavoriteThumbnail(imageURL: favorite.imageURL)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(favorite.name)
                            .font(.subheadline.weight(.bold))
                        if let variantName = favorite.variantName {
                            Text(variantName)
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(quickBuyAccentColor)
                        }
                        // 長いドメインでも個数が次の行に送られないよう、ドメインだけを中ほどで省いて 1 行に収める。
                        HStack(spacing: 0) {
                            Text(shopDomainText(favorite: favorite))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(" ・ \(favorite.quantity) 個")
                                .fixedSize()
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        // 一覧を開いたまま日数が過ぎた時にも文言が切り替わるよう、1 分ごとに描き直す。
                        // 1 分は、文言の最小の単位 (1 日) に対して遅れが目立たず、描き直しの負荷も小さい間隔。
                        TimelineView(.periodic(from: .now, by: 60)) { timeline in
                            if let reminder = favorite.reminder, isReminderDue(reminder: reminder, now: timeline.date) {
                                Text(reminderStatusText(reminder: reminder, now: timeline.date, locale: appTextLocale))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(reminderDueColor)
                            } else {
                                Text(reminderStatusText(reminder: favorite.reminder, now: timeline.date, locale: appTextLocale))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        lastCartInLabel(favorite: favorite)
                        lastPurchasedLabel(favorite: favorite)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if openingURL(favorite: favorite) != nil {
                Button(cartInButtonTitle(favorite: favorite, locale: appTextLocale)) {
                    cartInConfirmation = (favoriteID: favorite.id, shownAt: .now)
                }
                .font(.subheadline.weight(.heavy))
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle(radius: 10))
            }
        }
    }

    /// 保存先からお気に入りを読み直して表示に反映する。
    private func reload() {
        do {
            favorites = try loadFavorites(fileURL: favoritesFileURL)
            isLoadFailed = false
        } catch {
            isLoadFailed = true
        }
    }

    /// 保存先からお気に入りを読み直し、通知の許可の説明の画面を出す条件を満たしていれば出す。追加の画面・設定画面・アプリの中の購入画面を閉じた後に呼ぶ。
    private func reloadAndPresentNotificationPermissionExplanationIfNeeded() {
        reload()
        Task {
            await presentNotificationPermissionExplanationIfNeeded()
        }
    }

    /// 通知の許可の説明の画面を出す条件 (`shouldPresentNotificationPermissionExplanation`) を満たしていれば出す。
    ///
    /// 追加・編集・設定の画面、オンボーディング、アプリの中の購入画面が出ている間は出さない (同時には表示されず、出したつもりのまま表示されないため)。次にこの関数が呼ばれた時に出す。
    private func presentNotificationPermissionExplanationIfNeeded() async {
        guard shouldPresentNotificationPermissionExplanation(
            favoriteCount: favorites.count,
            authorizationStatus: await UNUserNotificationCenter.current().notificationSettings().authorizationStatus,
            isExplanationPresented: isNotificationPermissionExplanationPresented(userDefaults: .standard),
            isAnotherScreenPresented: isScreenCoveringFavoritesList(
                isEditingFavorite: editingFavorite != nil,
                isAddingFavorite: isAddingFavorite,
                isSettingsPresented: isSettingsPresented,
                isOnboardingPresented: isOnboardingPresented,
                isPurchaseScreenPresented: isPurchaseScreenPresented
            )
        ) else {
            return
        }
        isNotificationPermissionExplanationSheetPresented = true
    }

    /// 保存の操作を実行し、失敗した時はその旨を知らせる。成否にかかわらず、保存先の今の並びを表示に反映する。
    /// 操作で変わったリマインドに合わせて、通知の予約も取り消す・予約し直す。
    private func save(operation: () throws -> Void) {
        do {
            try performSavingWithReminderNotifications(fileURL: favoritesFileURL, center: .current(), operation: operation)
        } catch {
            isSaveFailed = true
        }
        reload()
    }
}

/// 「カートイン」の確認を、利用者が何も押さない時に出しておく秒数。
///
/// 8 秒は、確認の 2 行を読んで「開く」を押すのに足り、押し間違えて放っておいた確認が画面に残り続けない長さとして agent が決めた値 (実測した値ではない)。
/// 消えた後は、同じ行の「カートイン」を押せば同じ確認をまた出せる。
let cartInConfirmationSeconds: Double = 8

/// 「カートイン」の確認の地の色。画面の見本 (documents/design/mock-2026-11-18/project/Favorites.dc.html) の確認の色 `#111318`。「開く」の文字にも使う。
let cartInConfirmationBackgroundColor = Color(red: 0x11 / 255, green: 0x13 / 255, blue: 0x18 / 255)

/// 「カートイン」の確認の 2 行目の文字の色。画面の見本 (documents/design/mock-2026-11-18/project/Favorites.dc.html) の色 `#D5D9E0`。
let cartInConfirmationSecondaryTextColor = Color(red: 0xD5 / 255, green: 0xD9 / 255, blue: 0xE0 / 255)

/// お気に入りの一覧の行と編集の画面に出す、最後にカートインした日の行。1 度もカートインしていないお気に入りでは何も出さない。
/// 日付は今の時刻・端末の暦と地域・画面の文言の言語で出す (`lastCartInText(product:lastCartInAt:now:calendar:locale:region:)`)。
@ViewBuilder
func lastCartInLabel(favorite: Favorite) -> some View {
    if let lastCartInAt = favorite.lastCartInAt {
        Text(lastCartInText(product: favorite.product, lastCartInAt: lastCartInAt, now: .now, calendar: .current, locale: appTextLocale, region: Locale.current.region))
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

/// お気に入りの一覧の行と編集の画面に出す、最後に購入した日の行。アプリの中の購入画面で支払いを終えたと判定したことが無いお気に入りでは何も出さない。
/// 日付は今の時刻・端末の暦と地域・画面の文言の言語で出す (`lastPurchasedText(lastPurchasedAt:now:calendar:locale:region:)`)。
@ViewBuilder
func lastPurchasedLabel(favorite: Favorite) -> some View {
    if let lastPurchasedAt = favorite.lastPurchasedAt {
        Text(lastPurchasedText(lastPurchasedAt: lastPurchasedAt, now: .now, calendar: .current, locale: appTextLocale, region: Locale.current.region))
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

/// 「カートイン」の確認が指すお気に入りを、表示している並び (保存先から読んだもの) から返す。
///
/// `confirmation` は最後に「カートイン」を押した行のお気に入りの識別子と押した時刻 (確認を出していない時は nil)。`now` は表示する時刻。
/// 押した時刻から `cartInConfirmationSeconds` 秒たった時、その識別子のお気に入りが並びに無い時 (確認を出した後に削除された等)、
/// 開く URL を組み立てられない時は nil を返す (確認を出さない)。
func cartInConfirmationFavorite(confirmation: (favoriteID: UUID, shownAt: Date)?, favorites: [Favorite], now: Date) -> Favorite? {
    guard let confirmation, now.timeIntervalSince(confirmation.shownAt) < cartInConfirmationSeconds else {
        return nil
    }
    return favorites.first { $0.id == confirmation.favoriteID && openingURL(favorite: $0) != nil }
}

/// 「カートイン」の確認の 2 行目に出す文を `locale` の言語で返す。
///
/// Shopify の店の商品は、何を何個カートに入れて開くか (商品バリアントの名前を持つお気に入りでは、名前の後ろに足す)。
/// Amazon の商品は、何を何個カートに入れる Amazon の画面を開くか (開いただけではカートに入らないため、「カートに入れて開きます」と書かない)。
func cartInConfirmationText(favorite: Favorite, locale: Locale) -> String {
    switch favorite.product {
    case .shopify:
        String(localized: LocalizedStringResource("\([favorite.name, favorite.variantName].compactMap { $0 }.joined(separator: " ")) を \(favorite.quantity) 個カートに入れて開きます", locale: locale))
    case .amazon:
        String(localized: LocalizedStringResource("\(favorite.name) を \(favorite.quantity) 個カートに入れる Amazon の画面を開きます", locale: locale))
    }
}

/// 一覧の並べ替え (`onMove`) が渡す移動先を、`moveFavorite(id:destinationIndex:fileURL:)` の `destinationIndex` (移動した後の位置) に直して返す。
///
/// `onMove` の移動先は、移動する前の並びで「この位置の要素の前に差し込む」を表す (末尾の後ろは件数と同じ値)。
/// 元の位置より後ろへ移す時は、移すお気に入り自身が抜ける分だけ 1 つ前にずれる。
func destinationIndexAfterMove(sourceIndex: Int, destinationOffset: Int) -> Int {
    destinationOffset > sourceIndex ? destinationOffset - 1 : destinationOffset
}

/// 一覧の削除 (`onDelete`) が渡す位置 (表示している並び `favorites` の中の位置。複数のこともある) のお気に入りを、保存先から消す。
///
/// 位置を先に識別子へ直してから消す (1 件消すたびに後ろの位置がずれるため、位置のまま順に消すと別のお気に入りを消してしまう)。
func deleteFavorites(indexes: IndexSet, favorites: [Favorite], fileURL: URL) throws {
    for deletedFavoriteID in indexes.map({ favorites[$0].id }) {
        try deleteFavorite(id: deletedFavoriteID, fileURL: fileURL)
    }
}

#Preview {
    ContentView(reminderNotificationDelegate: ReminderNotificationDelegate())
}
