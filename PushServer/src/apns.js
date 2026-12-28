const encoder = new TextEncoder();
const MAX_PAYLOAD_BYTES = 4096;
// The provider token is reused until shortly before Apple's one-hour limit,
// and rebuilt when the configured credentials change.
let cachedToken;

function base64url(bytes) {
  return btoa(String.fromCharCode(...new Uint8Array(bytes)))
    .replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
}

async function providerToken(env) {
  const now = Math.floor(Date.now() / 1000);
  if (cachedToken?.pem === env.APNS_PRIVATE_KEY && cachedToken.keyID === env.APNS_KEY_ID &&
      cachedToken.teamID === env.APNS_TEAM_ID && now < cachedToken.expires) return cachedToken.token;
  const pem = env.APNS_PRIVATE_KEY?.replaceAll("\\n", "\n");
  if (!pem || !env.APNS_KEY_ID || !env.APNS_TEAM_ID) throw new Error("APNs credentials are missing");
  const encoded = pem.replace(/-----[A-Z ]+-----/g, "").replace(/\s/g, "");
  const key = await crypto.subtle.importKey("pkcs8", Uint8Array.from(atob(encoded), char => char.charCodeAt(0)),
    { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const header = base64url(encoder.encode(JSON.stringify({ alg: "ES256", kid: env.APNS_KEY_ID })));
  const claims = base64url(encoder.encode(JSON.stringify({ iss: env.APNS_TEAM_ID, iat: now })));
  const unsigned = `${header}.${claims}`;
  const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, encoder.encode(unsigned));
  const token = `${unsigned}.${base64url(signature)}`;
  cachedToken = { pem: env.APNS_PRIVATE_KEY, keyID: env.APNS_KEY_ID, teamID: env.APNS_TEAM_ID, expires: now + 3000, token };
  return token;
}

// The alert the app's notification service extension replaces with a preview.
export function notification(chatID, messageID) {
  return {
    aps: { alert: { title: "Relay", body: "New message" }, sound: "default", badge: 1, "mutable-content": 1, "thread-id": chatID },
    chatID, messageID,
  };
}

// Deliveries are remembered for a day, long enough to outlast Matrix retries
// and a seen message's push; no message text enters this table. The daily
// scheduled cleanup removes older rows, so a push makes no extra write.
export async function pruneDeliveries(env) {
  await env.DEVICES.prepare("DELETE FROM notification_deliveries WHERE claimed_until < ?")
    .bind(Date.now() - 86400000).run();
}

// Each device gets an event at most once, however often Matrix retries it.
// Keep a short lease while sending so concurrent callbacks cannot both send it.
export async function deliver(env, device, payload) {
  const now = Date.now();
  const claim = crypto.randomUUID();
  const acquired = await env.DEVICES.prepare(`
    INSERT INTO notification_deliveries (device_id, room_id, event_id, claim, claimed_until, sent)
    VALUES (?, ?, ?, ?, ?, 0)
    ON CONFLICT(device_id, room_id, event_id) DO UPDATE
      SET claim = excluded.claim, claimed_until = excluded.claimed_until
      WHERE notification_deliveries.sent = 0 AND notification_deliveries.claimed_until <= ?
    RETURNING claim
  `).bind(device.id, payload.chatID, payload.messageID, claim, now + 60000, now).first();
  if (!acquired) {
    const existing = await env.DEVICES.prepare(`
      SELECT sent FROM notification_deliveries WHERE device_id = ? AND room_id = ? AND event_id = ?
    `).bind(device.id, payload.chatID, payload.messageID).first();
    // An in-flight attempt must be retried if it fails, rather than silently
    // acknowledged. A successful earlier delivery is already complete.
    return existing?.sent === 1 ? "sent" : "failed";
  }
  // The row is found by its primary key; the claim check leaves a lease that
  // a later attempt took over untouched.
  const lease = [device.id, payload.chatID, payload.messageID, claim];
  const whereLease = "WHERE device_id = ? AND room_id = ? AND event_id = ? AND claim = ?";
  const release = () => env.DEVICES.prepare(`DELETE FROM notification_deliveries ${whereLease}`).bind(...lease).run();
  try {
    const result = await send(env, device, payload);
    if (result === "sent") {
      await env.DEVICES.prepare(`UPDATE notification_deliveries SET sent = 1 ${whereLease}`).bind(...lease).run();
    } else {
      await release();
    }
    return result;
  } catch (error) {
    await release();
    throw error;
  }
}

// Development builds get sandbox tokens and Developer ID or App Store builds
// production ones, and a token only works with its own environment. Each
// device remembers the one that last accepted it; a new device tries the
// configured environment first.
const APNS_HOSTS = { sandbox: "api.sandbox.push.apple.com", production: "api.push.apple.com" };

// Sends one alert and returns "sent", "expired" (the device was removed) or "failed".
async function send(env, device, payload) {
  const body = JSON.stringify(payload);
  if (encoder.encode(body).length > MAX_PAYLOAD_BYTES) throw new Error("APNs payload exceeds 4096 bytes");
  const preferred = device.environment in APNS_HOSTS ? device.environment : env.APNS_ENVIRONMENT;
  if (!(preferred in APNS_HOSTS)) throw new Error("Invalid APNs environment");
  const headers = {
    authorization: `bearer ${await providerToken(env)}`, "apns-topic": env.APNS_TOPIC,
    "apns-push-type": "alert", "apns-priority": "10", "apns-expiration": "0", "content-type": "application/json",
  };
  if (payload.messageID) {
    // Repeated pushes for one message replace each other on the device.
    const hash = await crypto.subtle.digest("SHA-256", encoder.encode(`${payload.chatID}\0${payload.messageID}`));
    headers["apns-collapse-id"] = base64url(hash);
  }
  for (const environment of [preferred, preferred === "sandbox" ? "production" : "sandbox"]) {
    const response = await fetch(`https://${APNS_HOSTS[environment]}/3/device/${device.token}`, {
      method: "POST", headers, body, redirect: "manual", signal: AbortSignal.timeout(15000),
    });
    if (response.ok) {
      if (device.environment !== environment) {
        await env.DEVICES.prepare("UPDATE devices SET environment = ? WHERE id = ? AND token = ?")
          .bind(environment, device.id, device.token).run();
      }
      return "sent";
    }
    const reason = (await response.json().catch(() => ({}))).reason;
    // BadDeviceToken can mean the other environment's token; try it once.
    if (response.status === 400 && reason === "BadDeviceToken") continue;
    // 410: the app was removed. Wrong topic: a token from an earlier bundle ID.
    if (response.status === 410 || (response.status === 400 && reason === "DeviceTokenNotForTopic")) break;
    console.error("APNs delivery failed", response.status, reason ?? "unknown");
    return "failed";
  }
  // A token may have rotated while this request was in flight.
  const removed = await env.DEVICES.prepare("DELETE FROM devices WHERE id = ? AND token = ? RETURNING id")
    .bind(device.id, device.token).first();
  return removed ? "expired" : "failed";
}
