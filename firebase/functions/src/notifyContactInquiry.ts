import { logger } from "firebase-functions";
import { defineSecret, projectID } from "firebase-functions/params";
import { onDocumentCreated } from "firebase-functions/v2/firestore";
import { notifyContactInquiryDocument } from "./contactInquiry";

/** slack-notification-setup skill の通知 bot の bot token (chat:write)。Secret Manager から起動時に読む。bannzai/Focus の通知と同じ bot */
const slackBotToken = defineSecret("SLACK_BOT_TOKEN");

/**
 * お問い合わせの文書が作られた時に、その内容を Slack に 1 件投稿する (`notifyContactInquiryDocument`)。
 * 形の合わない文書は投稿せずにログに残して終える。投稿に失敗した時は throw し、関数の失敗として Cloud Logging に残す
 * (再試行はしない。再試行を有効にすると、Slack が受け取ってから応答が失敗した時に同じ通知が 2 回届くため)。
 * リージョンは Firestore のデータベースと同じ asia-northeast1 (ADR 0004)。
 */
export const notifyContactInquiry = onDocumentCreated(
  {
    document: "contactInquiries/{contactInquiryID}",
    region: "asia-northeast1",
    secrets: [slackBotToken],
  },
  async (event) => {
    const result = await notifyContactInquiryDocument(
      event.data?.data(),
      event.params.contactInquiryID,
      projectID.value(),
      async (channel, text) => {
        const response = await fetch("https://slack.com/api/chat.postMessage", {
          method: "POST",
          headers: { "Content-Type": "application/json; charset=utf-8", authorization: `Bearer ${slackBotToken.value()}` },
          body: JSON.stringify({ channel, text }),
        });
        // HTTP の失敗と、Slack が 200 で返す ok: false (https://docs.slack.dev/reference/methods/chat.postMessage の Errors) の両方を失敗にする
        const body = (await response.json().catch(() => ({}))) as { ok?: boolean; error?: string };
        // Slack が error を返さない失敗 (HTTP の失敗で本文が JSON でない時) は、ログで見分けられるよう HTTP の状態の番号を名前にする
        return { ok: response.ok && body.ok === true, error: body.error ?? `http_${response.status}` };
      }
    );
    // 文書の中身はメールアドレスと内容を含むため、ログには文書の ID と結果 (形の誤りの場所) だけを残す
    if (result.kind === "skipped") {
      logger.error("contact inquiry has unexpected shape", { contactInquiryID: event.params.contactInquiryID, issues: result.issues });
      return;
    }
    logger.info("contact inquiry notified", { contactInquiryID: event.params.contactInquiryID, test: result.test });
  }
);
