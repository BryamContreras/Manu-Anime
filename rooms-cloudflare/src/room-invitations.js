import { HttpError, profileFor } from './auth.js';
import { roomCodePattern } from './room-code.js';

const invitationTtlMs = 30 * 60_000;
const invitationLimit = 50;

export async function listRoomInvitations(db, accountId, origin, now) {
  const { results } = await db.prepare(`
    SELECT i.id AS invitation_id, i.room_code, i.expires_at,
      a.id, a.display_name, a.tier, a.google_avatar, a.avatar_version
    FROM room_invitations i JOIN accounts a ON a.id = i.sender_id
    WHERE i.recipient_id = ?1 AND i.expires_at > ?2
    ORDER BY i.expires_at DESC, i.id
    LIMIT ?3
  `).bind(accountId, now, invitationLimit).all();
  return results.map((row) => ({
    id: row.invitation_id,
    roomCode: row.room_code,
    inviter: profileFor(row, origin),
    expiresAtMs: row.expires_at,
  }));
}

export async function sendRoomInvitation(env, senderId, recipientId, roomCode, now) {
  const code = typeof roomCode === 'string' ? roomCode.trim().toUpperCase() : '';
  if (!roomCodePattern.test(code)) throw new HttpError(400, 'El código de sala no es válido.');
  const db = env.ACCOUNT_DB;
  const friend = await db.prepare(`
    SELECT account_low FROM account_friendships
    WHERE account_low = min(?1, ?2) AND account_high = max(?1, ?2) AND accepted_at IS NOT NULL
  `).bind(senderId, recipientId).first();
  if (!friend) throw new HttpError(403, 'Solo puedes invitar a tus amigos.');

  const room = env.ROOM.get(env.ROOM.idFromName(code));
  const authorization = await room.fetch('https://room.internal/authorize-invitation', {
    method: 'POST',
    body: JSON.stringify({ senderId, recipientId, code }),
  });
  if (!authorization.ok) throw new HttpError(authorization.status, await authorization.text());

  const [, inserted, existing] = await db.batch([
    db.prepare(`DELETE FROM room_invitations WHERE id IN (
      SELECT id FROM room_invitations WHERE expires_at <= ?1 ORDER BY expires_at LIMIT 100
    )`).bind(now),
    db.prepare(`INSERT INTO room_invitations (id, sender_id, recipient_id, room_code, expires_at)
      SELECT ?1, ?2, ?3, ?4, ?5
      WHERE (SELECT COUNT(*) FROM room_invitations WHERE recipient_id = ?3 AND expires_at > ?6) < ?7
        AND (SELECT COUNT(*) FROM room_invitations WHERE sender_id = ?2 AND expires_at > ?6) < ?7
      ON CONFLICT (recipient_id, room_code) DO UPDATE SET
        id = excluded.id, sender_id = excluded.sender_id, expires_at = excluded.expires_at
      WHERE room_invitations.expires_at <= ?6
      RETURNING id
    `).bind(crypto.randomUUID(), senderId, recipientId, code, now + invitationTtlMs, now, invitationLimit),
    db.prepare('SELECT id FROM room_invitations WHERE recipient_id = ?1 AND room_code = ?2 AND expires_at > ?3')
      .bind(recipientId, code, now),
  ]);
  if (!inserted.results[0] && !existing.results[0]) {
    throw new HttpError(429, 'Se alcanzó el límite de invitaciones pendientes.');
  }
}

export async function dismissRoomInvitation(db, accountId, invitationId) {
  await db.prepare('DELETE FROM room_invitations WHERE recipient_id = ?1 AND id = ?2')
    .bind(accountId, invitationId).run();
}
