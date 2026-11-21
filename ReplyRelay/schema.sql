CREATE TABLE IF NOT EXISTS sessions (
  user_id TEXT PRIMARY KEY,
  relay_hash TEXT UNIQUE NOT NULL,
  credentials TEXT NOT NULL,
  profile TEXT NOT NULL,
  expires INTEGER NOT NULL,
  refresh_lock INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS reply_attempts (
  id TEXT PRIMARY KEY,
  expires INTEGER NOT NULL,
  post_id TEXT
);
