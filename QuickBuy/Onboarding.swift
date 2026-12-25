import SwiftUI

/// オンボーディングを最後まで見た (または飛ばした) ことの記録を、端末の設定の保存先 (`UserDefaults`) に入れる時のキー。
let onboardingCompletedKey = "isOnboardingCompleted"

/// この端末でオンボーディングを終えたことがあるかを返す。記録が無い時は false。
func isOnboardingCompleted(userDefaults: UserDefaults) -> Bool {
    userDefaults.bool(forKey: onboardingCompletedKey)
}

/// オンボーディングを終えたことを記録する。記録済みの時に呼んでも記録は変わらない。
func recordOnboardingCompleted(userDefaults: UserDefaults) {
    userDefaults.set(true, forKey: onboardingCompletedKey)
}

/// オンボーディングの 1 ページが伝えること。並びの順がページの順。
///
/// どんなアプリか・使い方・向いている商品を、初めて開いた人に順に伝える (https://github.com/bannzai/quickbuy/issues/103 )。
/// ホームの画面にはアプリ自体の説明を置かない決まり (https://github.com/bannzai/quickbuy/issues/101 ) のため、説明はこの画面だけに置く。
enum OnboardingPage: CaseIterable {
    /// どんなアプリで、何ができるか。
    case about
    /// 探す → お気に入り → カートイン → 店の画面で支払う、の使い方。
    case howToUse
    /// どんな商品を買うのに向いているか。
    case suitedProducts

    /// ページの上に大きく出す見出し。
    var title: LocalizedStringResource {
        switch self {
        case .about:
            "いつもの商品を\n探さずに買い直す"
        case .howToUse:
            "使い方"
        case .suitedProducts:
            "くり返し買う物に\n向いています"
        }
    }

    /// 見出しの上に出す絵の SF Symbols の名前。
    var symbolName: String {
        switch self {
        case .about:
            "cart"
        case .howToUse:
            "hand.tap"
        case .suitedProducts:
            "arrow.triangle.2.circlepath"
        }
    }

    /// 見出しの下に並べる項目。項目ごとの印 (SF Symbols の名前)・項目の見出し・説明。
    var items: [OnboardingItem] {
        switch self {
        case .about:
            [
                OnboardingItem(symbolName: "star", title: "買い直す商品をお気に入りに", description: "Shopify の店の商品を種類と個数を決めて残しておけます"),
                OnboardingItem(symbolName: "square.grid.2x2", title: "アプリとウィジェットから買い直す", description: "「カートイン」を押すと商品がカートに入った店の購入画面が開きます"),
                OnboardingItem(symbolName: "bell", title: "買う頃になったら知らせる", description: "お気に入りごとに何日ごとに知らせるかを決められます"),
            ]
        case .howToUse:
            [
                OnboardingItem(symbolName: "1.circle", title: "商品を探してお気に入りに", description: "ホームで商品を検索して種類と個数を選びます"),
                OnboardingItem(symbolName: "2.circle", title: "「カートイン」を押す", description: "お気に入りの一覧かホーム画面のウィジェットで押して確認に答えると店の購入画面が開きます"),
                OnboardingItem(symbolName: "3.circle", title: "支払いは店の画面で", description: "「カートイン」を押しただけでは購入されません\n支払いの確定は毎回あなたが店の画面で行います"),
            ]
        case .suitedProducts:
            [
                OnboardingItem(symbolName: "cup.and.saucer", title: "コーヒー豆・お茶", description: "切らす前に同じ物を買い足したい物"),
                OnboardingItem(symbolName: "bubbles.and.sparkles", title: "洗剤・シャンプー", description: "決まった銘柄と大きさを毎回買う日用品"),
                OnboardingItem(symbolName: "pawprint", title: "ペットフード・プロテイン", description: "なくなる時期がおおよそ決まっている物"),
            ]
        }
    }

    /// 項目の下に小さく出す補足。無いページは nil。
    var note: LocalizedStringResource? {
        switch self {
        case .about, .howToUse:
            nil
        case .suitedProducts:
            "Shopify で作られた店と日本の Amazon の商品が対象です\n毎回選び直す物や 1 回だけ買う物には向きません"
        }
    }

    /// このページの次のページ。最後のページでは nil。
    var next: OnboardingPage? {
        let pages = Self.allCases
        guard let index = pages.firstIndex(of: self), pages.index(after: index) < pages.endIndex else {
            return nil
        }
        return pages[pages.index(after: index)]
    }
}

/// オンボーディングのページに並べる項目 1 つ。
struct OnboardingItem {
    /// 項目の左に出す印の SF Symbols の名前。
    let symbolName: String
    /// 項目の見出し。
    let title: LocalizedStringResource
    /// 見出しの下に出す説明。
    let description: LocalizedStringResource
}

/// 初めてアプリを開いた時に出すオンボーディングの画面。`OnboardingPage` のページを横にめくって見せ、最後のページの「はじめる」か「スキップ」で閉じる。
struct OnboardingView: View {
    /// 記録の保存先。閉じる時に、終えたことをここへ記録する。
    let userDefaults: UserDefaults
    /// この画面を閉じる処理。「はじめる」と「スキップ」を押した時に呼ぶ。
    let onFinish: () -> Void

    /// 出しているページ。
    @State private var page = OnboardingPage.about

    /// めくれるページと、下に固定した「次へ」(最後のページは「はじめる」) のボタン、右上の「スキップ」。
    var body: some View {
        TabView(selection: $page) {
            ForEach(OnboardingPage.allCases, id: \.self) { page in
                OnboardingPageView(page: page)
                    .tag(page)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .always))
        .indexViewStyle(.page(backgroundDisplayMode: .always))
        .safeAreaInset(edge: .top) {
            HStack {
                Spacer()
                if page.next != nil {
                    Button("スキップ", action: finish)
                        .font(.subheadline.bold())
                        .foregroundStyle(.secondary)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("onboardingSkipButton")
                }
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 20)
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                if let next = page.next {
                    withAnimation {
                        page = next
                    }
                } else {
                    finish()
                }
            } label: {
                // 三項演算子で文字列を選ぶと String になって訳されないため、Text ごと選ぶ。
                (page.next == nil ? Text("はじめる") : Text("次へ"))
                    .bold()
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityIdentifier("onboardingNextButton")
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .tint(quickBuyAccentColor)
    }

    /// 終えたことを記録して閉じる。
    private func finish() {
        recordOnboardingCompleted(userDefaults: userDefaults)
        onFinish()
    }
}

/// オンボーディングの 1 ページ。絵・見出し・項目・補足を縦に並べる。
struct OnboardingPageView: View {
    /// 出すページ。
    let page: OnboardingPage

    /// 絵・見出し・項目・補足。文字を大きくした端末でも読み切れるよう、縦にスクロールできるようにする。
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Image(systemName: page.symbolName)
                    .font(.system(size: 56, weight: .bold))
                    .foregroundStyle(.tint)
                    .frame(maxWidth: .infinity)
                    .frame(height: 160)
                    .background(quickBuyAccentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 20))
                    .accessibilityHidden(true)
                Text(page.title)
                    .font(.title.weight(.black))
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(page.items.indices, id: \.self) { index in
                        itemRow(item: page.items[index])
                    }
                }
                if let note = page.note {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            // 下のページの印 (点) と重ならないよう、その高さ分を空ける。
            .padding(.bottom, 48)
        }
    }

    /// 項目 1 つ分の行。印・見出し・説明。
    private func itemRow(item: OnboardingItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.symbolName)
                .font(.headline.weight(.bold))
                .foregroundStyle(.tint)
                .frame(width: 36, height: 36)
                .background(quickBuyAccentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.callout.bold())
                Text(item.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

#Preview {
    OnboardingView(userDefaults: .standard) {}
}
