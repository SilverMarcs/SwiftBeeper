package dispatch

import (
	"encoding/json"
	"testing"

	"maunium.net/go/mautrix/event"
)

func decodeContent(t *testing.T, raw string) event.MessageEventContent {
	t.Helper()
	var content event.MessageEventContent
	if err := json.Unmarshal([]byte(raw), &content); err != nil {
		t.Fatal(err)
	}
	return content
}

func TestPrepareForwardedContentStripsRelationsAndProfile(t *testing.T) {
	content := decodeContent(t, `{
		"msgtype": "m.notice",
		"body": "hello @bob",
		"m.mentions": {"user_ids": ["@bob:example.com"]},
		"m.relates_to": {"rel_type": "m.thread", "event_id": "$root", "m.in_reply_to": {"event_id": "$reply"}},
		"com.beeper.per_message_profile": {"id": "x", "displayname": "Someone"}
	}`)
	if !prepareForwardedContent(&content, event.EventMessage) {
		t.Fatal("text should be forwardable")
	}
	if content.MsgType != event.MsgText {
		t.Errorf("msgtype = %q, want m.text", content.MsgType)
	}
	if content.RelatesTo != nil || content.BeeperPerMessageProfile != nil {
		t.Error("relation or profile survived")
	}
	if content.Mentions == nil || len(content.Mentions.UserIDs) != 0 {
		t.Errorf("mentions = %+v, want empty", content.Mentions)
	}
}

func TestPrepareForwardedContentKeepsEncryptedMedia(t *testing.T) {
	content := decodeContent(t, `{
		"msgtype": "m.image",
		"body": "a caption",
		"filename": "IMG_1.jpg",
		"info": {"mimetype": "image/jpeg", "w": 10, "h": 20},
		"file": {"url": "mxc://example.com/abc", "v": "v2", "key": {"k": "key"}, "iv": "iv", "hashes": {"sha256": "h"}}
	}`)
	if !prepareForwardedContent(&content, event.EventMessage) {
		t.Fatal("media should be forwardable")
	}
	if content.File == nil || content.File.URL != "mxc://example.com/abc" || content.Info.Width != 10 {
		t.Errorf("media lost: %+v", content)
	}
	if content.GetCaption() != "a caption" {
		t.Errorf("caption = %q", content.GetCaption())
	}
}

func TestPrepareForwardedContentRemovesForwardedNotice(t *testing.T) {
	content := decodeContent(t, `{
		"msgtype": "m.text",
		"body": "↷ Forwarded\nhi",
		"format": "org.matrix.custom.html",
		"formatted_body": "<p data-mx-forwarded-notice>↷ Forwarded</p>hi"
	}`)
	prepareForwardedContent(&content, event.EventMessage)
	if content.Body != "hi" || content.FormattedBody != "hi" {
		t.Errorf("notice kept: %q / %q", content.Body, content.FormattedBody)
	}
}

func TestPrepareForwardedContentRejectsNonMessages(t *testing.T) {
	verification := decodeContent(t, `{"msgtype": "m.key.verification.request", "body": "verify"}`)
	if prepareForwardedContent(&verification, event.EventMessage) {
		t.Error("verification request should not be forwardable")
	}
	empty := decodeContent(t, `{"msgtype": "m.text", "body": "  "}`)
	if prepareForwardedContent(&empty, event.EventMessage) {
		t.Error("empty text should not be forwardable")
	}
}

func TestSplitCaption(t *testing.T) {
	media := decodeContent(t, `{
		"msgtype": "m.image",
		"body": "look",
		"filename": "IMG_1.jpg",
		"format": "org.matrix.custom.html",
		"formatted_body": "<b>look</b>",
		"url": "mxc://example.com/abc"
	}`)
	caption := splitCaption(&media)
	if media.Body != "IMG_1.jpg" || media.FileName != "" || media.FormattedBody != "" || media.GetCaption() != "" {
		t.Errorf("media kept its caption: %+v", media)
	}
	if caption.Body != "look" || caption.FormattedBody != "<b>look</b>" || caption.MsgType != event.MsgText {
		t.Errorf("caption = %+v", caption)
	}
}
