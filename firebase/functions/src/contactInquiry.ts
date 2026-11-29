import { z } from "zod";

/**
 * Firestore の `contactInquiries/{contactInquiryID}` の文書のうち、Slack の通知に使うキーの形。
 * 書くのはアプリの `QuickBuy/ContactFormView.swift` の `sendContactInquiry` で、キーと値の決まりは `firebase/firestore.rules` が正。
 * 送った時刻 `createdDateTime` は通知に出さないため読まない。
 */
export const ContactInquirySchema = z.object({
  /** 問い合わせの種別。値の並びは `QuickBuy/ContactInquiry.swift` の `ContactInquiryType` と同じ */
  inquiryType: z.enum(["bug", "feedback", "other"]),
  /** 利用者が書いた内容 */
  content: z.string(),
  /** 返信先のメールアドレス。運営者が返信する時にだけ使う */
  emailAddress: z.string(),
  /** 送った人の Firebase Auth の匿名の uid */
  userID: z.string(),
  /** 送ったアプリのバージョン (例: `1.0.0 (15)`)。アプリが読めなかった時は無い */
  appVersion: z.string().optional(),
  /** アプリの DEBUG ビルドから送った時に true。通知をテスト用のチャンネルに送る */
  test: z.boolean(),
});

/** Slack に通知する問い合わせ 1 件 */
export type ContactInquiry = z.infer<typeof ContactInquirySchema>;

/** 種別ごとの、通知に出す日本語の名前。アプリのフォームの選択肢の日本語の名前 (`contactInquiryTypeTitle(inquiryType:locale:)`) と同じ */
const inquiryTypeLabels: Record<ContactInquiry["inquiryType"], string> = {
  bug: "バグ・不具合",
  feedback: "ご意見・ご要望",
  other: "その他",
};

/**
 * 利用者が入れた文字列を、Slack の投稿の本文にそのまま文字として出す形にして返す。
 * Slack は本文の `<` と `>` の間を、メンション (`<!channel>`) とリンク (`<URL|表示の文字>`) として読むため、
 * `&`・`<`・`>` を `&amp;`・`&lt;`・`&gt;` にする (https://docs.slack.dev/messaging/formatting-message-text#escaping)。
 * 文書はセキュリティルールを満たせばアプリを通さずにも作れるため、どの値も利用者が自由に入れたものとして扱う。
 * @param text 文書の値
 * @return Slack の書式として読まれない形の値
 */
export function escapedSlackText(text: string): string {
  return text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

/**
 * Slack の投稿の本文に載せる、問い合わせの内容の文字数の上限 (エスケープした後の数)。
 * Slack の text の上限 40,000 文字 (https://docs.slack.dev/reference/methods/chat.postMessage ) から、ほかの行 (返信先 254 文字・UserID・
 * バージョン 64 文字・コンソールの URL のエスケープ後) に 5,000 文字を残した値。内容の上限 10,000 文字は、`&` `<` `>` を 5 文字に置き換えると
 * 最大 50,000 文字になるため、ここで切る。アプリを通さずに長い文書 ID で作った文書は、URL の行が長くなって上限を超え得る
 * (影響はその文書自身の通知が届かないことだけで、残るリスクとして ADR 0004 に書いた)
 */
export const slackContentMaxLength = 35_000;

/**
 * エスケープした内容を、Slack の本文に載せられる長さにして返す。上限を超える時は先頭から上限までにし、続きが Firestore にあることを書き足す。
 * 文字はコードポイントで数え、サロゲートペアの途中で切らない。
 * @param escapedContent `escapedSlackText` を通した内容
 * @return 本文に載せる内容
 */
export function slackContentText(escapedContent: string): string {
  const characters = Array.from(escapedContent);
  if (characters.length <= slackContentMaxLength) {
    return escapedContent;
  }
  return `${characters.slice(0, slackContentMaxLength).join("")}\n…(長いため途中まで。全文は上の Firestore の文書にある)`;
}

/**
 * 問い合わせ 1 件を Slack に投稿する本文にして返す。文書の値は `escapedSlackText` を通して載せる。
 * 本文はメールアドレスと内容を含むため、ログに出さない。
 * @param inquiry 問い合わせの文書の中身
 * @param contactInquiryID 文書の ID。Firebase のコンソールで文書を開く URL に使う
 * @param projectID 文書のある Firebase のプロジェクトの ID
 * @return Slack の投稿の本文 (chat.postMessage の `text`)
 */
export function contactInquiryMessage(inquiry: ContactInquiry, contactInquiryID: string, projectID: string): string {
  return [
    "📬 新しいお問い合わせ",
    "",
    `[種別] ${inquiryTypeLabels[inquiry.inquiryType]}`,
    `[返信先] ${escapedSlackText(inquiry.emailAddress)}`,
    `[UserID] ${escapedSlackText(inquiry.userID)}`,
    // アプリが Info.plist からバージョンを読めなかった時はキーが無い。運営者が「空」と取り違えないよう、読めなかったことを文字で出す
    `[AppVersion] ${inquiry.appVersion === undefined ? "不明" : escapedSlackText(inquiry.appVersion)}`,
    // コンソールの URL はパスの `/` を `~2F` にした形 (Firebase のコンソールで文書を開いた時のアドレスバーの形)
    `[Firestore] https://console.firebase.google.com/project/${projectID}/firestore/databases/-default-/data/~2FcontactInquiries~2F${encodeURIComponent(contactInquiryID)}`,
    "",
    "━━━━━━━━━━━━━━━━━━━━",
    slackContentText(escapedSlackText(inquiry.content)),
    "━━━━━━━━━━━━━━━━━━━━",
  ].join("\n");
}

/**
 * 通知を投稿する Slack のチャンネルを選ぶ。
 * DEBUG ビルドからの問い合わせ (`test` が true) はテスト用のチャンネル `#test-notification`、それ以外は `#quickbuy-notification` に送る
 * (決まりは bannzai/castle の `home/.claude/documents/rules/slack-test-notification-channel.md`)。
 * @param test 問い合わせの `test`
 * @return 投稿先のチャンネル名
 */
export function contactInquiryChannel(test: boolean): string {
  return test ? "#test-notification" : "#quickbuy-notification";
}

/** Slack の chat.postMessage で本文を 1 件投稿し、応答の `ok` と `error` を返す関数。テストでは送らずに受け取った引数を記録するものに差し替える */
export type PostSlackMessage = (channel: string, text: string) => Promise<{ ok: boolean; error?: string }>;

/**
 * chat.postMessage の HTTP の応答から、投稿できたかを返す。
 * HTTP の失敗と、Slack が HTTP 200 で返す `ok: false` (https://docs.slack.dev/reference/methods/chat.postMessage の Errors) の両方を失敗にする。
 * @param httpOK HTTP の状態が 2xx か
 * @param httpStatus HTTP の状態の番号
 * @param body 応答の本文を JSON として読んだ値 (読めなかった時は undefined)
 * @return 投稿できたかと、失敗の時のエラーの名前
 */
export function slackPostResult(httpOK: boolean, httpStatus: number, body: unknown): { ok: boolean; error?: string } {
  const slackBody = typeof body === "object" && body !== null ? (body as { ok?: unknown; error?: unknown }) : {};
  if (httpOK && slackBody.ok === true) {
    return { ok: true };
  }
  // Slack が error を返さない失敗 (HTTP の失敗で本文が JSON でない時) は、ログで見分けられるよう HTTP の状態の番号を名前にする
  return { ok: false, error: typeof slackBody.error === "string" ? slackBody.error : `http_${httpStatus}` };
}

/**
 * 問い合わせの文書 1 件を通知した結果。
 * `skipped` は形の合わない文書、`duplicate` は同じ文書の作成のイベントが前に通知を済ませていた (Firestore は 1 つのイベントを複数回届けることがある) ことを表し、どちらも Slack に送らなかった
 */
export type ContactInquiryNotificationResult =
  | { kind: "notified"; test: boolean }
  | { kind: "skipped"; issues: { path: PropertyKey[]; code: string }[] }
  | { kind: "duplicate" };

/**
 * 作られた問い合わせの文書 1 件を Slack に通知する。
 * 形の合わない文書 (文書が無い時を含む) は送らずに `skipped` を返す。投稿の前に `claimNotification` で文書に通知の印を付け、
 * 既に印があれば送らずに `duplicate` を返す (Firestore は同じ作成のイベントを複数回届けることがある。https://firebase.google.com/docs/functions/firestore-events#limitations )。
 * 印を付けてから投稿するため、投稿に失敗した文書は通知されないまま残る (同じ通知を 2 回送らない方を選んだ)。Slack が失敗 (`ok` が false) を返した時は throw する。
 * @param documentData 文書の中身 (Firestore のイベントの `data()`)
 * @param contactInquiryID 文書の ID
 * @param projectID 文書のある Firebase のプロジェクトの ID
 * @param claimNotification 文書に通知の印を付け、付けられたら true、既に付いていたら false を返す関数
 * @param postSlackMessage 本文を送る関数
 * @return 通知した結果
 */
export async function notifyContactInquiryDocument(
  documentData: unknown,
  contactInquiryID: string,
  projectID: string,
  claimNotification: () => Promise<boolean>,
  postSlackMessage: PostSlackMessage
): Promise<ContactInquiryNotificationResult> {
  const result = ContactInquirySchema.safeParse(documentData);
  if (!result.success) {
    return { kind: "skipped", issues: result.error.issues.map((issue) => ({ path: issue.path, code: issue.code })) };
  }
  if (!(await claimNotification())) {
    return { kind: "duplicate" };
  }
  const response = await postSlackMessage(
    contactInquiryChannel(result.data.test),
    contactInquiryMessage(result.data, contactInquiryID, projectID)
  );
  if (!response.ok) {
    // error は slackPostResult が失敗の時に必ず入れる。差し替えた投稿の関数が入れなかった時だけ、名前が無いことを示す unknown にする
    throw new Error(`Slack chat.postMessage failed (${response.error ?? "unknown"}) for contact inquiry ${contactInquiryID}`);
  }
  return { kind: "notified", test: result.data.test };
}
