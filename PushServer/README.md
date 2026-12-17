# Relay push Worker

A personal Cloudflare Worker that forwards Matrix notifications to APNs. D1
holds device registrations and one day of delivery IDs for retry and cross-device
seen-message suppression. A daily cron prunes delivery IDs. The Worker keeps no
room preferences, messages, Matrix sessions or encryption keys.

## Upgrading from server-side filtering

Enable Notification (NSE) Filtering and the Relay App Group for
`com.SilverMarcs.Relay.NotificationService`. Refresh signing profiles, including
the Developer ID profile in `RELAY_NOTIFICATION_PROFILE`. Verify the signed
extension on iOS and macOS.

Upgrade and open Relay on every installation and deploy the matching Worker
in the same rollout. Opening the new app registers that device for ID-only
callbacks. Push rules are shared across devices. Older clients can reinstall
legacy rules or depend on the old preference endpoint and exception flags.
Until the old Worker is replaced, its stored blocks can hide eligible alerts.
On each device, check a muted message, a personal mention, a followed Slack
thread and a message seen on the other device. Check that quiet replies leave
unread counts and chat order unchanged.
After verifying delivery and the rollback window, remove the unused D1 table
with `DROP TABLE IF EXISTS notification_blocks`. Fresh databases omit it.

The current Worker is at <https://relay-push.zabirraihan.workers.dev>.
Cloudflare holds the Worker secrets. The private registration configuration
lives outside this repo.

## Deploy

From this folder:

```sh
npm ci
npx wrangler login --device
npx wrangler d1 create relay-push-devices
```

For a fresh deployment, copy the returned database ID into `wrangler.jsonc`.
Then create the table and set the Worker secrets:

```sh
npx wrangler d1 execute relay-push-devices --remote --file schema.sql
npx wrangler secret put PUSH_SECRET
npx wrangler secret put APNS_KEY_ID
npx wrangler secret put APNS_TEAM_ID
npx wrangler secret put APNS_PRIVATE_KEY < /absolute/path/to/AuthKey.p8
npm run deploy
```

Use a random value of at least 32 characters for `PUSH_SECRET`, such as the output
of `openssl rand -hex 32`. Save the same value privately for app registration.
`APNS_PRIVATE_KEY` is the complete Apple `.p8` file. Secrets belong in Wrangler,
never in source control. `APNS_TOPIC` is the app bundle ID. `APNS_ENVIRONMENT` is
the environment a new device tries first. Development-signed builds get sandbox
tokens and Developer ID builds production ones; the Worker tries the other
environment when APNs rejects a token, then remembers per device which one
accepted it. A token both reject, or one for another bundle ID, is removed.

The deploy command prints your public HTTPS Worker URL. `/health` returns
`{"ok":true}`; it is a liveness check, not a credential or delivery check.

## How registration and delivery work

1. The app obtains an APNs token and chooses a persistent installation ID.
2. It calls `PUT /devices/{installationID}` with
   `Authorization: Bearer <PUSH_SECRET>` and `{"token":"APNs-token"}`.
3. The Worker returns a random `pushkey`, `app_id`, and `gatewayPath`. Repeating
   registration updates the APNs token while preserving the pushkey.
4. Using its existing Beeper Matrix login, the app registers an HTTP pusher via
   `POST /_matrix/client/v3/pushers/set`:

```json
{
  "pushkey": "returned-pushkey",
  "kind": "http",
  "app_id": "returned-app_id",
  "app_display_name": "Relay",
  "device_display_name": "My iPhone",
  "lang": "en",
  "append": true,
  "data": {
    "url": "https://your-worker.workers.dev/_matrix/push/v1/notify",
    "format": "event_id_only"
  }
}
```

Relay requests the [Matrix ID-only callback](https://spec.matrix.org/latest/push-gateway-api/).
The homeserver can send the event and room IDs, counts and device routing
data without sender profiles or message bodies. The random device pushkey
authorizes forwarding without exposing the registration secret to Matrix.
The Worker ignores any extra content or tweaks and sends APNs a generic
mutable alert with the room ID (`chatID`) and event ID (`messageID`).
It rejects unknown or expired devices, returns a retryable error for transient
APNs failures and skips count-only updates.

### On-device filtering

The app atomically publishes muted room IDs with their expiry, archived and
Low Priority room IDs, and recently seen event IDs to its App Group. Changes
from other devices take effect after this installation syncs. Sign-out clears
the snapshots. The extension checks seen IDs before fetching an event and
checks again at delivery, including when a preview fails or times out.

Personal mentions and Slack threads you started or follow bypass room blocks.
Seen events remain silent even for those exceptions. Decrypted personal mentions
are recognized from the user IDs in `m.mentions`. Room-wide mentions, generic
highlights and high priority cannot bypass a block. The extension discards
edits, redactions and reactions to other people's messages.

Both gateway entry points share per-device event deduplication and APNs
collapse IDs. Transient failures release their lease for Matrix to retry.

### Matrix push rules

Matrix still filters ordinary muted messages before sending pushes. Relay
checks its account-wide overrides on launch and reconnect. It keeps the
master switch first and checks personal mentions before Slack thread rules
and room mutes. The same rules control local unread counts and chat order.
An encrypted mention visible only after decryption can bypass a local mute
if the event reaches the extension. The device cannot recover a push that
the homeserver already suppressed.

For Slack replies, the rules check threads you started, room-wide mentions,
then threads you follow. Each follow keeps its existing rule ID and shared
activity timestamp, expiring after 14 quiet days. The final
`com.silvermarcs.relay.slack_threads` rule keeps other replies quiet.
A reply also posted to the channel still counts toward room activity.

For blocked rooms the extension verifies exceptions from the event itself.
It checks personal mention IDs on the outer and decrypted event. For thread
replies it checks the cached or fetched root author and, when needed, the
specific account follow rule. This lets a follow on another device take effect
without waiting for local sync. A room-wide mention alone cannot bypass a
mute. If the extension cannot confirm an exception, the blocked room stays
quiet. An exception verified before decryption fails can still deliver the
original alert.

The app requests notification permission after login and registers automatically
at launch or when returning to the foreground. Settings has one Notifications
row with Allow when permission is missing and Reconnect once allowed.
Sign-out removes this installation's
Matrix pusher and Worker registration. Other apps' pushers are preserved.

Personal builds read `App/Configuration/PushConfiguration.private.json`, an
ignored resource containing `serverURL` and `registrationSecret`. Xcode includes
it directly; no project generator or configuration script is required. The
registration secret matches the Worker's `PUSH_SECRET`. Apple signing must use
a provisioning profile with the Push Notifications capability.

The app's Notification Service Extension prepares previews on iPhone, iPad,
and Mac. Relay shares its existing Matrix login and backup decryption key only
with that signed extension through Keychain. The extension fetches the notified
event and decrypts encrypted messages on the device. It does not start sync,
open the app database, or maintain a second Olm account. The Worker receives
no Matrix credentials or decryption keys.

The extension caches room and sender details for one hour, falling back to
older details if a refresh fails. Thumbnails are reused by media URI. For
encrypted messages it reuses the last verified encrypted session backup per
room and sending device for up to 24 hours. On a miss, session change or
decryption failure it checks the backup version and fetches the session again.
The cache is scoped to the homeserver, account and device. It contains no
message bodies, recovery key or decrypted session keys. A normal message
with a warm cache needs only the event request.

Open Relay once after installation or login to enable previews. Keychain access
is available after the device's first unlock following a restart. If the key
has not reached Beeper's backup yet, the device is offline, or the extension
times out, eligible messages use the original alert. Known blocked rooms stay
quiet unless the extension has already identified an exception. If the system
never runs the extension or it fails to call the handler, the original APNs
alert can still appear.

`DELETE /devices/{installationID}` uses the shared bearer secret. On logout, also
remove the Matrix pusher using the app's authenticated Matrix session.

Sync often shows a message in Relay before its Matrix push reaches the Worker.
When an incoming message row enters the visible viewport of an open chat or
thread, the app calls
`POST /seen-messages` with the shared bearer secret and
`{"messages":[{"chatID":"!room:server","messageID":"$event"}]}` (at most 200).
The Worker records each one as already delivered to every registered device,
so a later push for it sends nothing. This is not a read receipt: the chat's
read state on Matrix is unchanged. A push already sent to APNs is not
recalled. The extension can still suppress it if seen locally.
The app retains up to 2,000 observed message IDs for 24 hours across launches,
using the time they were shown rather than a bridge's original send time.
Failed reports stay queued and retry on new observations and activation; iOS
also gives the final uploads background time when leaving Relay. No message
text is persisted by this tracking. The foreground delegate checks suppression
before awaiting notification settings and also recognizes fallback pushes whose
extension did not set a category.

For trusted callers that already have notification text, `POST /notify` accepts
the same bearer secret and
`{"title":"Sender","body":"Message","chatID":"room","messageID":"event"}`.
Optional `deviceID` selects one of your installations; otherwise it sends to all
your registered devices. Optional `isMention: true` identifies a personal
mention and bypasses room suppression. Use the original chat and message IDs
so a direct send and a Matrix callback cannot become two notifications.

## Local development

Create an ignored `.dev.vars` file containing `PUSH_SECRET`, `APNS_KEY_ID`,
`APNS_TEAM_ID`, and `APNS_PRIVATE_KEY` (PEM with escaped `\n` newlines). Then:

```sh
npx wrangler d1 execute relay-push-devices --local --file schema.sql
npm run dev
```

`npm run build` bundles without deploying. Local enrollment and database access
can be checked with Wrangler; verify real APNs delivery on the deployed Worker
and an actual device.

Run the extension's filtering and fallback checks from the repository root
on macOS using a temporary output directory.

```sh
out=$(mktemp -d)
xcslot run -- swiftc -target arm64-apple-macos26.2 \
  SharedNotifications/{NotificationFilter,KeychainItem}.swift \
  NotificationService/{NotificationDelivery,NotificationPreview}.swift \
  scripts/test_notification_filter.swift -o "$out/filter-tests" && "$out/filter-tests"
rm -f "$out/filter-tests"
rmdir "$out"
```
