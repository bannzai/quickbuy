import { strict as assert } from "node:assert";
import { describe, it } from "node:test";
import {
  ContactInquiry,
  ContactInquirySchema,
  PostSlackMessage,
  contactInquiryChannel,
  contactInquiryMessage,
  escapedSlackText,
  slackContentMaxLength,
  slackContentText,
  notifyContactInquiryDocument,
  slackPostResult,
} from "./contactInquiry";

/** iOS の `sendContactInquiry` が書くのと同じキーの文書の中身 (送った時刻を含む) */
const documentData = {
  inquiryType: "bug",
  content: "カートインを押しても購入画面が開かない\n2 回目から",
  emailAddress: "user@example.com",
  userID: "uid-1",
  appVersion: "1.0.0 (15)",
  test: false,
  createdDateTime: new Date(0),
};

describe("ContactInquirySchema", () => {
  it("アプリが書く文書を読める (送った時刻は読まずに捨てる)", () => {
    assert.deepEqual(ContactInquirySchema.parse(documentData), {
      inquiryType: "bug",
      content: "カートインを押しても購入画面が開かない\n2 回目から",
      emailAddress: "user@example.com",
      userID: "uid-1",
      appVersion: "1.0.0 (15)",
      test: false,
    });
  });

  it("appVersion の無い文書を読める", () => {
    assert.equal(ContactInquirySchema.parse({ ...documentData, appVersion: undefined }).appVersion, undefined);
  });

  it("決まった種別のほかの種別の文書は読まない", () => {
    assert.equal(ContactInquirySchema.safeParse({ ...documentData, inquiryType: "bugs" }).success, false);
  });

  it("test の無い文書は読まない", () => {
    assert.equal(ContactInquirySchema.safeParse({ ...documentData, test: undefined }).success, false);
  });

  it("文書が無い時は読まない", () => {
    assert.equal(ContactInquirySchema.safeParse(undefined).success, false);
  });
});

describe("contactInquiryMessage", () => {
  /** 上の文書を読んだ問い合わせ */
  const inquiry: ContactInquiry = ContactInquirySchema.parse(documentData);

  it("種別・返信先・送った人・バージョン・コンソールの URL・内容を 1 つの本文にする", () => {
    assert.equal(
      contactInquiryMessage(inquiry, "inquiry-1", "quickbuy-app-prod"),
      [
        "📬 新しいお問い合わせ",
        "",
        "[種別] バグ・不具合",
        "[返信先] user@example.com",
        "[UserID] uid-1",
        "[AppVersion] 1.0.0 (15)",
        "[Firestore] https://console.firebase.google.com/project/quickbuy-app-prod/firestore/databases/-default-/data/~2FcontactInquiries~2Finquiry-1",
        "",
        "━━━━━━━━━━━━━━━━━━━━",
        "カートインを押しても購入画面が開かない\n2 回目から",
        "━━━━━━━━━━━━━━━━━━━━",
      ].join("\n")
    );
  });

  it("種別ごとに、アプリの選択肢と同じ名前を出す", () => {
    assert.match(contactInquiryMessage({ ...inquiry, inquiryType: "feedback" }, "i", "p"), /^\[種別\] ご意見・ご要望$/m);
    assert.match(contactInquiryMessage({ ...inquiry, inquiryType: "other" }, "i", "p"), /^\[種別\] その他$/m);
  });

  it("バージョンが無い時は不明と出す", () => {
    assert.match(contactInquiryMessage({ ...inquiry, appVersion: undefined }, "i", "p"), /^\[AppVersion\] 不明$/m);
  });
});

describe("contactInquiryChannel", () => {
  it("DEBUG ビルドからの問い合わせはテスト用のチャンネルに送る", () => {
    assert.equal(contactInquiryChannel(true), "#test-notification");
  });

  it("それ以外は本番のチャンネルに送る", () => {
    assert.equal(contactInquiryChannel(false), "#quickbuy-notification");
  });
});

describe("escapedSlackText", () => {
  it("& < > を Slack の書式として読まれない形にする", () => {
    assert.equal(escapedSlackText("<!channel> & <https://example.com|コンソール>"), "&lt;!channel&gt; &amp; &lt;https://example.com|コンソール&gt;");
  });

  it("既に &amp; の形の文字列も、& を先に置き換えてそのまま文字として出す", () => {
    assert.equal(escapedSlackText("&lt;"), "&amp;lt;");
  });

  it("書式の記号を含まない文字列はそのまま返す", () => {
    assert.equal(escapedSlackText("カートインが開かない * _ ~ `"), "カートインが開かない * _ ~ `");
  });
});

describe("contactInquiryMessage の、利用者が入れた値の扱い", () => {
  it("内容・返信先・UserID・バージョンのメンションとリンクの記号を文字として出す", () => {
    const message = contactInquiryMessage(
      { inquiryType: "other", content: "<!channel> 見て", emailAddress: "<mailto:a@b|x>", userID: "<@U1>", appVersion: "<1.0>", test: false },
      "inquiry-1",
      "p"
    );
    assert.doesNotMatch(message, /<!channel>|<mailto:|<@U1>|<1\.0>/);
    assert.match(message, /^&lt;!channel&gt; 見て$/m);
    assert.match(message, /^\[返信先\] &lt;mailto:a@b\|x&gt;$/m);
    assert.match(message, /^\[UserID\] &lt;@U1&gt;$/m);
    assert.match(message, /^\[AppVersion\] &lt;1\.0&gt;$/m);
  });
});

describe("notifyContactInquiryDocument", () => {
  /** 受け取った投稿先と本文を記録し、決めた応答を返す投稿の関数を作る */
  function recordingPost(response: { ok: boolean; error?: string }): { post: PostSlackMessage; calls: { channel: string; text: string }[] } {
    const calls: { channel: string; text: string }[] = [];
    return {
      calls,
      post: async (channel, text) => {
        calls.push({ channel, text });
        return response;
      },
    };
  }

  /** 通知の印をまだ付けていない文書として、印を付けられたと答える */
  const claimed = async () => true;

  it("同じ文書の通知の印が既にある時は投稿しない (同じイベントが 2 回届いた時)", async () => {
    const { post, calls } = recordingPost({ ok: true });
    assert.deepEqual(await notifyContactInquiryDocument(documentData, "inquiry-1", "p", async () => false, post), { kind: "duplicate" });
    assert.equal(calls.length, 0);
  });

  it("形の合わない文書は、通知の印を付けずに終える", async () => {
    const { post } = recordingPost({ ok: true });
    let claimCount = 0;
    await notifyContactInquiryDocument({ ...documentData, test: "yes" }, "inquiry-1", "p", async () => { claimCount += 1; return true; }, post);
    assert.equal(claimCount, 0);
  });

  it("アプリが書く文書を本番のチャンネルに 1 件投稿する", async () => {
    const { post, calls } = recordingPost({ ok: true });
    assert.deepEqual(await notifyContactInquiryDocument(documentData, "inquiry-1", "quickbuy-app-prod", claimed, post), { kind: "notified", test: false });
    assert.equal(calls.length, 1);
    assert.equal(calls[0].channel, "#quickbuy-notification");
    assert.equal(calls[0].text, contactInquiryMessage(ContactInquirySchema.parse(documentData), "inquiry-1", "quickbuy-app-prod"));
  });

  it("DEBUG ビルドからの文書はテスト用のチャンネルに投稿する", async () => {
    const { post, calls } = recordingPost({ ok: true });
    assert.deepEqual(await notifyContactInquiryDocument({ ...documentData, test: true }, "inquiry-1", "p", claimed, post), { kind: "notified", test: true });
    assert.equal(calls[0].channel, "#test-notification");
  });

  it("形の合わない文書は投稿せず、誤りの場所だけを返す (値は返さない)", async () => {
    const { post, calls } = recordingPost({ ok: true });
    const result = await notifyContactInquiryDocument({ ...documentData, inquiryType: "bugs" }, "inquiry-1", "p", claimed, post);
    assert.equal(calls.length, 0);
    assert.equal(result.kind, "skipped");
    assert.deepEqual(result.kind === "skipped" ? result.issues.map((issue) => issue.path) : [], [["inquiryType"]]);
    assert.doesNotMatch(JSON.stringify(result), /user@example\.com|カートイン/);
  });

  it("文書が無い時は投稿しない", async () => {
    const { post, calls } = recordingPost({ ok: true });
    assert.equal((await notifyContactInquiryDocument(undefined, "inquiry-1", "p", claimed, post)).kind, "skipped");
    assert.equal(calls.length, 0);
  });

  it("Slack が失敗を返した時は、Slack のエラーの名前を付けて throw する", async () => {
    const { post } = recordingPost({ ok: false, error: "not_in_channel" });
    await assert.rejects(notifyContactInquiryDocument(documentData, "inquiry-1", "p", claimed, post), /not_in_channel.*inquiry-1/);
  });
});

describe("slackPostResult", () => {
  it("HTTP 200 で ok: true なら投稿できた", () => {
    assert.deepEqual(slackPostResult(true, 200, { ok: true, ts: "1" }), { ok: true });
  });

  it("HTTP 200 でも ok: false なら、Slack のエラーの名前で失敗にする", () => {
    assert.deepEqual(slackPostResult(true, 200, { ok: false, error: "channel_not_found" }), { ok: false, error: "channel_not_found" });
  });

  it("本文が JSON でない時は、HTTP の状態の番号で失敗にする", () => {
    assert.deepEqual(slackPostResult(true, 200, undefined), { ok: false, error: "http_200" });
  });

  it("HTTP 500 は本文に ok: true があっても失敗にする", () => {
    assert.deepEqual(slackPostResult(false, 500, { ok: true }), { ok: false, error: "http_500" });
  });
});

describe("Slack の本文の長さ", () => {
  it("内容が上限 10,000 文字のすべてを置き換える記号でも、本文は Slack の上限 40,000 文字に収まる", () => {
    const message = contactInquiryMessage(
      { inquiryType: "bug", content: "<".repeat(10000), emailAddress: `${"a".repeat(242)}@example.com`, userID: "u".repeat(128), appVersion: "<".repeat(64), test: false },
      "i".repeat(20),
      "quickbuy-app-prod"
    );
    assert.ok(Array.from(message).length <= 40000, `本文の長さ ${Array.from(message).length}`);
    assert.match(message, /全文は下の Firestore の文書にある/);
  });

  it("上限ちょうどの内容は切らない", () => {
    const content = "あ".repeat(slackContentMaxLength);
    assert.equal(slackContentText(content), content);
  });

  it("上限を 1 文字超える内容は上限までにして、続きがあることを書き足す", () => {
    const text = slackContentText("あ".repeat(slackContentMaxLength + 1));
    assert.ok(text.startsWith("あ".repeat(slackContentMaxLength) + "\n…"));
    assert.ok(!text.startsWith("あ".repeat(slackContentMaxLength + 1)));
  });

  it("サロゲートペアの文字を途中で切らない", () => {
    assert.ok(slackContentText("😀".repeat(slackContentMaxLength + 1)).startsWith("😀".repeat(slackContentMaxLength) + "\n"));
  });
});
