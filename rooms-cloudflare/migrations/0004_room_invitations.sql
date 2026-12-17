CREATE TABLE room_invitations (
  id TEXT PRIMARY KEY NOT NULL,
  sender_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  recipient_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  room_code TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  UNIQUE (recipient_id, room_code),
  CHECK (sender_id <> recipient_id)
);

CREATE INDEX room_invitations_mailbox ON room_invitations(recipient_id, expires_at);
CREATE INDEX room_invitations_sender ON room_invitations(sender_id, expires_at);
CREATE INDEX room_invitations_expiry ON room_invitations(expires_at);
