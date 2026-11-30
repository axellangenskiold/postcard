-- Postcard schema. No phone numbers anywhere, on purpose (design doc §13).
-- ponytail: D1 enforces foreign keys, so account deletion / expiry is one DELETE + cascades.

CREATE TABLE users (
  id           TEXT PRIMARY KEY,
  apple_sub    TEXT UNIQUE NOT NULL,
  created_at   INTEGER NOT NULL,
  suspended_at INTEGER
);

CREATE TABLE sessions (
  token_hash TEXT PRIMARY KEY,            -- sha256 of the bearer token; the token itself is never stored
  user_id    TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  expires_at INTEGER NOT NULL
);

CREATE TABLE postcards (
  id            TEXT PRIMARY KEY,
  sender_id     TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  sender_name   TEXT NOT NULL,            -- signed per card ("From Sara"), like a real postcard
  note          TEXT NOT NULL,
  stamp_id      TEXT NOT NULL,
  postmark_city TEXT,
  status        TEXT NOT NULL,            -- draft | published | recalled
  created_at    INTEGER NOT NULL,
  published_at  INTEGER,
  expires_at    INTEGER
);
CREATE INDEX postcards_sender ON postcards(sender_id);
CREATE INDEX postcards_expiry ON postcards(status, expires_at);

CREATE TABLE media (
  id          TEXT PRIMARY KEY,
  postcard_id TEXT NOT NULL REFERENCES postcards(id) ON DELETE CASCADE,
  kind        TEXT NOT NULL,              -- photo | thumb | gif | og
  position    INTEGER NOT NULL,
  r2_key      TEXT NOT NULL,
  bytes       INTEGER                     -- NULL until uploaded
);
CREATE INDEX media_postcard ON media(postcard_id);

CREATE TABLE deliveries (
  token       TEXT PRIMARY KEY,
  postcard_id TEXT NOT NULL REFERENCES postcards(id) ON DELETE CASCADE,
  channel     TEXT NOT NULL,              -- messages | whatsapp | link
  created_at  INTEGER NOT NULL,
  recalled_at INTEGER,
  claimed_by  TEXT REFERENCES users(id) ON DELETE SET NULL
);
CREATE INDEX deliveries_postcard ON deliveries(postcard_id);
CREATE INDEX deliveries_claimed ON deliveries(claimed_by);

CREATE TABLE reports (
  id          TEXT PRIMARY KEY,
  token       TEXT NOT NULL,
  postcard_id TEXT NOT NULL,
  reason      TEXT NOT NULL,
  created_at  INTEGER NOT NULL,
  status      TEXT NOT NULL               -- open | actioned | dismissed
);

CREATE TABLE blocks (
  user_id         TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  blocked_user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  PRIMARY KEY (user_id, blocked_user_id)
);
