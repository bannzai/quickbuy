import Foundation
import Testing
@testable import QuickBuy

/// オンボーディングを出すかの記録と、ページの並び・文言を確かめる。
struct OnboardingTests {
    /// ほかのテストと端末の設定に触れない、このテストだけの記録の保存先を作って `body` に渡し、終わったら消す。
    private func withTemporaryUserDefaults(body: (UserDefaults) throws -> Void) throws {
        let suiteName = "OnboardingTests-\(UUID().uuidString)"
        let userDefaults = try #require(UserDefaults(suiteName: suiteName))
        defer {
            userDefaults.removePersistentDomain(forName: suiteName)
        }
        try body(userDefaults)
    }

    // MARK: - 終えた記録

    /// 記録の無い端末 (初めて開いた端末) では、終えていない扱いになる (オンボーディングを出す)。
    @Test func 記録の無い端末では終えていない() throws {
        try withTemporaryUserDefaults { userDefaults in
            #expect(!isOnboardingCompleted(userDefaults: userDefaults))
        }
    }

    /// 記録すると終えた扱いになり、もう一度記録しても終えたまま変わらない。
    @Test func 記録すると終えた扱いになり何度記録しても変わらない() throws {
        try withTemporaryUserDefaults { userDefaults in
            recordOnboardingCompleted(userDefaults: userDefaults)
            #expect(isOnboardingCompleted(userDefaults: userDefaults))
            recordOnboardingCompleted(userDefaults: userDefaults)
            #expect(isOnboardingCompleted(userDefaults: userDefaults))
        }
    }

    /// 記録のキーは、配布済みのアプリが書いた記録を読めるよう変えない。変えると、終えた人にもオンボーディングがもう一度出る。
    @Test func 記録のキーが変わっていない() throws {
        try withTemporaryUserDefaults { userDefaults in
            userDefaults.set(true, forKey: "isOnboardingCompleted")
            #expect(isOnboardingCompleted(userDefaults: userDefaults))
        }
    }

    /// 開発者メニューで記録を消すと、終えていない状態に戻る (次の起動でもう一度出る)。記録が無い時に消しても変わらない。
    @Test func 記録を消すと終えていない状態に戻る() throws {
        try withTemporaryUserDefaults { userDefaults in
            resetOnboardingCompleted(userDefaults: userDefaults)
            #expect(!isOnboardingCompleted(userDefaults: userDefaults))
            recordOnboardingCompleted(userDefaults: userDefaults)
            resetOnboardingCompleted(userDefaults: userDefaults)
            #expect(!isOnboardingCompleted(userDefaults: userDefaults))
        }
    }

    // MARK: - ページ

    /// ページは、どんなアプリか → 使い方 → 向いている商品 の順に進み、最後のページの次は無い (「はじめる」で閉じる)。
    @Test func ページはアプリの説明と使い方と向いている商品の順に進む() {
        #expect(OnboardingPage.allCases == [.about, .howToUse, .suitedProducts])
        #expect(OnboardingPage.about.next == .howToUse)
        #expect(OnboardingPage.howToUse.next == .suitedProducts)
        #expect(OnboardingPage.suitedProducts.next == nil)
    }

    /// 使い方のページは、支払いを本人が店の画面で行うことを伝える (アプリが購入を完了させないこと。documents/adr/0003)。
    @Test func 使い方のページは支払いを店の画面で行うことを伝える() {
        let japaneseTexts = OnboardingPage.howToUse.items.flatMap { [text(resource: $0.title, locale: japaneseLocale), text(resource: $0.description, locale: japaneseLocale)] }
        #expect(japaneseTexts.contains { $0.contains("購入されません") })
        #expect(japaneseTexts.contains { $0.contains("店の画面") })
    }

    /// 向いている商品のページは、対象が Shopify の店と日本の Amazon の商品であることを伝える。
    @Test func 向いている商品のページは対象がShopifyの店とAmazonの商品であることを伝える() throws {
        let note = text(resource: try #require(OnboardingPage.suitedProducts.note), locale: japaneseLocale)
        #expect(note.contains("Shopify"))
        #expect(note.contains("Amazon"))
    }

    /// 全ページの見出し・項目・補足は、日本語のほかの 8 言語で訳が引ける (原文の日本語のまま出ない)。
    @Test(arguments: ["en", "es", "fr", "de", "pt-BR", "ko", "zh-Hans", "zh-Hant"])
    func 全ページの文言はほかの言語に訳されている(languageIdentifier: String) {
        let locale = Locale(identifier: languageIdentifier)
        for page in OnboardingPage.allCases {
            for resource in [page.title] + page.items.flatMap({ [$0.title, $0.description] }) + [page.note].compactMap({ $0 }) {
                #expect(text(resource: resource, locale: locale) != text(resource: resource, locale: japaneseLocale), "\(languageIdentifier) \(page) \(text(resource: resource, locale: japaneseLocale))")
            }
        }
    }

    /// 原文の言語 (日本語) の locale。
    private let japaneseLocale = Locale(identifier: "ja")

    /// `resource` を `locale` の言語で引いた文字列を返す。
    private func text(resource: LocalizedStringResource, locale: Locale) -> String {
        var localizedResource = resource
        localizedResource.locale = locale
        return String(localized: localizedResource)
    }
}
