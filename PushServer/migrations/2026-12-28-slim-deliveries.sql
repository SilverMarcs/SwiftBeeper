-- Run once on the deployed database, after or before deploying the matching
-- Worker (both versions work with either table):
--   npx wrangler d1 execute relay-push-devices --remote --file migrations/2026-12-28-slim-deliveries.sql
-- Fresh databases get this layout from schema.sql.

-- Left over from server-side filtering, which Relay no longer uses.
DROP TABLE IF EXISTS notification_blocks;

-- Rebuild notification_deliveries without a rowid and without the claim
-- index: a delivery writes about half as many rows. The table holds only a
-- day of delivery IDs, which are copied across.
CREATE TABLE IF NOT EXISTS notification_deliveries_new (
  device_id TEXT NOT NULL,
  room_id TEXT NOT NULL,
  event_id TEXT NOT NULL,
  claim TEXT NOT NULL,
  claimed_until INTEGER NOT NULL,
  sent INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (device_id, room_id, event_id)
) WITHOUT ROWID;
INSERT OR IGNORE INTO notification_deliveries_new (device_id, room_id, event_id, claim, claimed_until, sent)
  SELECT device_id, room_id, event_id, claim, claimed_until, sent FROM notification_deliveries;
DROP TABLE notification_deliveries;
ALTER TABLE notification_deliveries_new RENAME TO notification_deliveries;
CREATE INDEX IF NOT EXISTS notification_deliveries_expiry ON notification_deliveries (claimed_until);
