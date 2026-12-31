package notifications

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"slices"
	"strings"
	"time"

	"maunium.net/go/mautrix"
	"maunium.net/go/mautrix/event"
	"maunium.net/go/mautrix/id"
)

// Reactions lead with the name and photo used in this room. Use the
// account profile for missing details and for ordinary messages.
func senderProfile(ctx context.Context, cli *mautrix.Client, store cache, roomID id.RoomID, userID id.UserID, preferRoom bool) (name string, avatar id.ContentURIString) {
	if preferRoom {
		member := metadata(store, "room-senders", roomID.String()+"\x00"+userID.String(), func(out *event.MemberEventContent) error {
			return cli.StateEvent(ctx, roomID, event.StateMember, userID.String(), out)
		})
		name, avatar = strings.TrimSpace(member.Displayname), member.AvatarURL
		if name != "" && avatar != "" {
			return
		}
	}
	profile := metadata(store, "profiles", userID.String(), func(out *mautrix.RespUserProfile) error {
		fetched, err := cli.GetProfile(ctx, userID)
		if err == nil && fetched != nil {
			*out = *fetched
		}
		return err
	})
	if name == "" {
		name = strings.TrimSpace(profile.DisplayName)
	}
	if avatar == "" {
		avatar = id.ContentURIString(profile.AvatarURL.String())
	}
	if name == "" {
		name = userID.String()
	}
	return name, avatar
}

// Apple needs real additional recipients for group communication presentation.
// Read only a bounded prefix of this room's response, with no per-member calls.
const recipientLimit = 8

func fetchRecipients(ctx context.Context, cli *mautrix.Client, store cache, roomID id.RoomID, me, sender id.UserID) []Participant {
	// Share the list across senders. Keep one extra entry so removing
	// the current sender still leaves up to recipientLimit people.
	members := metadata(store, "room-recipients", roomID.String(), func(out *[]Participant) error {
		*out = fetchRoomRecipients(ctx, cli, roomID, me)
		if *out == nil {
			return errors.New("room recipients unavailable")
		}
		return nil
	})
	members = slices.DeleteFunc(members, func(p Participant) bool { return p.ID == string(sender) })
	return members[:min(len(members), recipientLimit)]
}

func fetchRoomRecipients(ctx context.Context, cli *mautrix.Client, roomID id.RoomID, me id.UserID) []Participant {
	ctx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	_, resp, err := cli.MakeFullRequestWithResp(ctx, mautrix.FullRequest{
		Method:           http.MethodGet,
		URL:              cli.BuildClientURL("v3", "rooms", roomID, "joined_members"),
		DontReadResponse: true,
	})
	if err != nil {
		return nil
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil
	}
	decoder := json.NewDecoder(io.LimitReader(resp.Body, 64*1024))
	if token, err := decoder.Token(); err != nil || token != json.Delim('{') {
		return nil
	}
	if token, err := decoder.Token(); err != nil || token != "joined" {
		return nil
	}
	if token, err := decoder.Token(); err != nil || token != json.Delim('{') {
		return nil
	}
	recipients := make([]Participant, 0, recipientLimit+1)
	for decoder.More() && len(recipients) < cap(recipients) {
		token, err := decoder.Token()
		if err != nil {
			break
		}
		userID, ok := token.(string)
		if !ok {
			break
		}
		var member struct {
			Name string `json:"display_name"`
		}
		if decoder.Decode(&member) != nil {
			break
		}
		localpart, _, _ := strings.Cut(strings.TrimPrefix(userID, "@"), ":")
		if userID == "" || userID == string(me) || strings.HasSuffix(localpart, "bot") {
			continue
		}
		name := strings.TrimSpace(member.Name)
		if name == "" {
			name = userID
		}
		recipients = append(recipients, Participant{ID: userID, Name: truncate(name, 120)})
	}
	return recipients
}

// fetchAvatar downloads a small thumbnail of uri for the notification's
// sender or room picture, or returns nil. Media at an mxc URI never changes,
// so a cached thumbnail is always current.
func fetchAvatar(ctx context.Context, cli *mautrix.Client, store cache, uri id.ContentURIString) []byte {
	parsed, err := uri.Parse()
	if err != nil || parsed.IsEmpty() {
		return nil
	}
	if data := store.read("avatars", string(uri), 0); data != nil {
		return data
	}
	// Authenticated Matrix media stays on the homeserver. A small thumbnail
	// bounds both the extension's memory use and its image-decoding work.
	resp, err := cli.DownloadThumbnail(ctx, parsed, 128, 128,
		mautrix.DownloadThumbnailExtra{Method: "scale"})
	if err != nil {
		return nil
	}
	defer resp.Body.Close()
	const maximumBytes = 256 * 1024
	if resp.StatusCode != http.StatusOK || resp.ContentLength > maximumBytes {
		return nil
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, maximumBytes+1))
	if err != nil || len(data) > maximumBytes || !strings.HasPrefix(http.DetectContentType(data), "image/") {
		return nil
	}
	store.write("avatars", string(uri), data)
	return data
}
