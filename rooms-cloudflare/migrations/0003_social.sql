CREATE TABLE account_friendships (
  account_low TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  account_high TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  requested_by TEXT NOT NULL,
  requested_at INTEGER NOT NULL,
  accepted_at INTEGER,
  PRIMARY KEY (account_low, account_high),
  CHECK (account_low < account_high),
  CHECK (requested_by IN (account_low, account_high))
);

CREATE INDEX account_friendships_other_side ON account_friendships(account_high, account_low);
CREATE INDEX account_friendships_pending_sender ON account_friendships(requested_by) WHERE accepted_at IS NULL;

CREATE TABLE account_presence (
  token_hash TEXT PRIMARY KEY NOT NULL REFERENCES account_sessions(token_hash) ON DELETE CASCADE,
  status INTEGER NOT NULL CHECK (status IN (1, 2)),
  expires_at INTEGER NOT NULL
);

CREATE INDEX account_sessions_account ON account_sessions(account_id);

ALTER TABLE accounts ADD COLUMN social_search_name TEXT COLLATE NOCASE GENERATED ALWAYS AS (
  lower(replace(replace(replace(replace(replace(replace(replace(
    replace(replace(replace(replace(replace(replace(replace(display_name,
      'Á', 'a'), 'á', 'a'), 'É', 'e'), 'é', 'e'), 'Í', 'i'), 'í', 'i'),
      'Ó', 'o'), 'ó', 'o'), 'Ú', 'u'), 'ú', 'u'), 'Ü', 'u'), 'ü', 'u'), 'Ñ', 'n'), 'ñ', 'n'))
) VIRTUAL;

CREATE INDEX accounts_social_name ON accounts(social_search_name, id);
