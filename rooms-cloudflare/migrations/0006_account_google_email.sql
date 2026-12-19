ALTER TABLE accounts ADD COLUMN google_email TEXT COLLATE NOCASE;

CREATE INDEX accounts_google_email_idx ON accounts(google_email)
  WHERE google_email IS NOT NULL;
