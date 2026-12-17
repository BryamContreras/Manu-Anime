CREATE TABLE accounts (
  id TEXT PRIMARY KEY NOT NULL,
  google_subject TEXT NOT NULL UNIQUE,
  display_name TEXT NOT NULL,
  google_avatar TEXT,
  avatar BLOB,
  avatar_version TEXT
);

CREATE TABLE account_sessions (
  token_hash TEXT PRIMARY KEY NOT NULL,
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  expires_at INTEGER NOT NULL
);
CREATE INDEX account_sessions_expiration ON account_sessions(expires_at);

CREATE TABLE account_login_attempts (
  id TEXT PRIMARY KEY NOT NULL,
  google_state TEXT NOT NULL UNIQUE,
  poll_token_hash TEXT NOT NULL,
  nonce TEXT NOT NULL,
  verifier TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  callback_started INTEGER NOT NULL DEFAULT 0,
  account_id TEXT REFERENCES accounts(id) ON DELETE CASCADE,
  failed INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX account_login_attempts_expiration ON account_login_attempts(expires_at);
