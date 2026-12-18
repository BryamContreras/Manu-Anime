import { authenticatedAccountSession, HttpError, profileFor, readObject } from './auth.js';
import { dismissRoomInvitation, listRoomInvitations, sendRoomInvitation } from './room-invitations.js';
import { roomCodePattern } from './room-code.js';

const accountIdPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const presenceTtlMs = 210_000;
const presenceWriteIntervalMs = 20_000;
const limits = { search: 36, read: 60, change: 24, presence: 30 };
const attempts = new Map();
const presenceLabels = { 1: 'online', 2: 'in_room' };
const searchAccents = { á: 'a', é: 'e', í: 'i', ó: 'o', ú: 'u', ü: 'u', ñ: 'n' };
const roomInvitationsPath = '/v1/social/room-invitations';
const friendsPath = '/v1/social/friends';

function response(value, status = 200) {
  return Response.json(value, { status, headers: { 'Cache-Control': 'no-store' } });
}

function checkRate(accountId, operation, now) {
  let entry = attempts.get(accountId);
  if (!entry || entry.expiresAt <= now) {
    if (attempts.size >= 2048) {
      for (const [key, candidate] of attempts) {
        if (candidate.expiresAt <= now) attempts.delete(key);
      }
      if (attempts.size >= 2048) throw new HttpError(429, 'Inténtalo de nuevo en un minuto.');
    }
    entry = { expiresAt: now + 60_000, search: 0, read: 0, change: 0, presence: 0 };
    attempts.set(accountId, entry);
  }
  if (++entry[operation] > limits[operation]) {
    throw new HttpError(429, 'Espera un momento antes de volver a intentarlo.');
  }
}

function searchTerm(value) {
  const name = (value ?? '').trim();
  if (name.length > 60 || /[\p{Cc}\p{Cf}]/u.test(name)) {
    throw new HttpError(400, 'Escribe un nombre de entre 2 y 30 caracteres.');
  }
  if ([...name].length < 2) return null;
  if ([...name].length > 30) {
    throw new HttpError(400, 'Escribe un nombre de entre 2 y 30 caracteres.');
  }
  return name.normalize('NFC').toLowerCase()
    .replace(/[áéíóúüñ]/gu, (character) => searchAccents[character])
    .replace(/[\\%_]/gu, '\\$&');
}

function otherAccount(id, ownId) {
  if (typeof id !== 'string' || !accountIdPattern.test(id)) {
    throw new HttpError(400, 'La cuenta elegida no es válida.');
  }
  const normalized = id.toLowerCase();
  if (normalized === ownId.toLowerCase()) {
    throw new HttpError(400, 'Ya estás usando esa cuenta.');
  }
  return normalized;
}

const pair = (ownId, otherId) => ownId < otherId ? [ownId, otherId] : [otherId, ownId];

export async function friendRoomCandidates(db, ownId, accountId, now) {
  const friendId = otherAccount(accountId, ownId);
  const [low, high] = pair(ownId, friendId);
  const [friendship, rooms] = await db.batch([
    db.prepare(`SELECT account_low FROM account_friendships
      WHERE account_low = ?1 AND account_high = ?2 AND accepted_at IS NOT NULL`).bind(low, high),
    db.prepare(`SELECT room_code FROM (
        SELECT p.room_code, p.expires_at, 1 AS reported
        FROM account_sessions s JOIN account_presence p ON p.token_hash = s.token_hash
        WHERE s.account_id = ?1 AND s.expires_at > ?3 AND p.expires_at > ?3
          AND p.status = 2 AND p.room_code IS NOT NULL
        UNION ALL
        SELECT room_code, expires_at, 0 AS reported FROM room_invitations
        WHERE sender_id = ?1 AND recipient_id = ?2 AND expires_at > ?3
      ) GROUP BY room_code ORDER BY MAX(reported) DESC, MAX(expires_at) DESC LIMIT 8`)
      .bind(friendId, ownId, now),
  ]);
  if (!friendship.results[0]) throw new HttpError(403, 'La cuenta elegida no está en tus amigos.');
  return { friendId, codes: rooms.results.map(({ room_code }) => room_code).filter((code) => roomCodePattern.test(code)) };
}

async function removeFriend(db, ownId, accountId) {
  const other = otherAccount(accountId, ownId);
  const [low, high] = pair(ownId, other);
  await db.prepare(`DELETE FROM account_friendships
    WHERE account_low = ?1 AND account_high = ?2 AND accepted_at IS NOT NULL`).bind(low, high).run();
  return response({ ok: true });
}

async function listFriends(db, ownId, origin, now) {
  const { results } = await db.prepare(`
    SELECT a.id, a.display_name, a.tier, a.google_avatar, a.avatar_version,
      (SELECT MAX(p.status)
        FROM account_sessions s JOIN account_presence p ON p.token_hash = s.token_hash
        WHERE s.account_id = a.id AND s.expires_at > ?2 AND p.expires_at > ?2) AS presence
    FROM account_friendships f
    JOIN accounts a ON a.id = CASE WHEN f.account_low = ?1 THEN f.account_high ELSE f.account_low END
    WHERE (f.account_low = ?1 OR f.account_high = ?1) AND f.accepted_at IS NOT NULL
    ORDER BY presence DESC, a.display_name COLLATE NOCASE, a.id
  `).bind(ownId, now).all();
  return response({
    friends: results.map((row) => ({
      ...profileFor(row, origin),
      presence: presenceLabels[row.presence] ?? 'offline',
    })),
  });
}

async function listRequests(db, ownId, origin) {
  const { results } = await db.prepare(`
    SELECT a.id, a.display_name, a.tier, a.google_avatar, a.avatar_version, f.requested_by
    FROM account_friendships f
    JOIN accounts a ON a.id = CASE WHEN f.account_low = ?1 THEN f.account_high ELSE f.account_low END
    WHERE (f.account_low = ?1 OR f.account_high = ?1) AND f.accepted_at IS NULL
    ORDER BY f.requested_at DESC, a.id
  `).bind(ownId).all();
  const incoming = [];
  const outgoing = [];
  for (const row of results) {
    (row.requested_by === ownId ? outgoing : incoming).push(profileFor(row, origin));
  }
  return response({ incoming, outgoing });
}

async function searchAccounts(db, ownId, origin, term) {
  const prefix = searchTerm(term);
  if (!prefix) return response({ results: [] });
  const { results } = await db.prepare(`
    SELECT a.id, a.display_name, a.tier, a.google_avatar, a.avatar_version,
      f.requested_by, f.accepted_at
    FROM accounts a
    LEFT JOIN account_friendships f
      ON f.account_low = min(?1, a.id) AND f.account_high = max(?1, a.id)
    WHERE a.id <> ?1 AND a.social_search_name LIKE ?2 ESCAPE '\\'
    ORDER BY a.social_search_name, a.id
    LIMIT 20
  `).bind(ownId, prefix + '%').all();
  return response({
    results: results.map((row) => ({
      ...profileFor(row, origin),
      relation: row.accepted_at !== null ? 'friend'
        : row.requested_by === ownId ? 'outgoing' : row.requested_by ? 'incoming' : 'none',
    })),
  });
}

async function sendRequest(db, ownId, accountId, now) {
  const target = otherAccount(accountId, ownId);
  const [low, high] = pair(ownId, target);
  const [inserted, existing] = await db.batch([
    // The unique pair and pending limit are evaluated against the same transaction.
    db.prepare(`INSERT INTO account_friendships (account_low, account_high, requested_by, requested_at)
      SELECT ?1, ?2, ?3, ?4
      WHERE EXISTS (SELECT 1 FROM accounts WHERE id = ?5)
        AND (SELECT COUNT(*) FROM account_friendships WHERE requested_by = ?3 AND accepted_at IS NULL) < 100
      ON CONFLICT (account_low, account_high) DO NOTHING
      RETURNING requested_by`).bind(low, high, ownId, now, target),
    db.prepare(`SELECT f.requested_by, f.accepted_at
      FROM accounts a
      LEFT JOIN account_friendships f ON f.account_low = ?1 AND f.account_high = ?2
      WHERE a.id = ?3`).bind(low, high, target),
  ]);
  const current = existing.results[0];
  if (!current) throw new HttpError(404, 'No se encontró esa cuenta.');
  if (inserted.results[0] || (current.requested_by === ownId && current.accepted_at === null)) {
    return response({ ok: true });
  }
  if (current.accepted_at !== null) throw new HttpError(409, 'Esta persona ya está en tus amigos.');
  if (current.requested_by) {
    throw new HttpError(409, 'Esta persona ya te envió una solicitud. Puedes aceptarla en Solicitudes.');
  }
  throw new HttpError(429, 'Cancela alguna solicitud pendiente para poder enviar otra.');
}

async function changeRequest(db, ownId, accountId, action, now) {
  const other = otherAccount(accountId, ownId);
  const [low, high] = pair(ownId, other);
  let changed;
  if (action === 'accept') {
    changed = await db.prepare(`UPDATE account_friendships SET accepted_at = ?1
      WHERE account_low = ?2 AND account_high = ?3 AND requested_by <> ?4 AND accepted_at IS NULL
      RETURNING account_low`).bind(now, low, high, ownId).first();
  } else if (action === 'decline' || action === 'cancel') {
    const sender = action === 'cancel' ? ownId : other;
    changed = await db.prepare(`DELETE FROM account_friendships
      WHERE account_low = ?1 AND account_high = ?2 AND requested_by = ?3 AND accepted_at IS NULL
      RETURNING account_low`).bind(low, high, sender).first();
  } else {
    throw new HttpError(400, 'La acción de amistad no es válida.');
  }
  if (!changed) throw new HttpError(404, 'Esta solicitud ya no está disponible.');
  return response({ ok: true });
}

async function updatePresence(db, tokenHash, status, roomCode, now) {
  if (status === 'offline') {
    await db.prepare('DELETE FROM account_presence WHERE token_hash = ?').bind(tokenHash).run();
    return response({ ok: true });
  }
  if (status !== 'online' && status !== 'in_room') {
    throw new HttpError(400, 'El estado de conexión no es válido.');
  }
  const code = status === 'in_room' && roomCode != null ? roomCode : null;
  if (code !== null && (typeof code !== 'string' || !roomCodePattern.test(code))) {
    throw new HttpError(400, 'El código de sala no es válido.');
  }
  await db.prepare(`
    INSERT INTO account_presence (token_hash, status, expires_at, room_code)
    SELECT token_hash, ?1, min(expires_at, ?2), ?6
    FROM account_sessions WHERE token_hash = ?3 AND expires_at > ?4
    ON CONFLICT (token_hash) DO UPDATE SET status = excluded.status, expires_at = excluded.expires_at,
      room_code = excluded.room_code
    WHERE account_presence.status <> excluded.status OR account_presence.room_code IS NOT excluded.room_code
      OR account_presence.expires_at <= excluded.expires_at - ?5
  `).bind(status === 'in_room' ? 2 : 1, now + presenceTtlMs, tokenHash, now, presenceWriteIntervalMs, code).run();
  return response({ ok: true });
}

export async function handleSocialRequest(request, env) {
  try {
    if (!env.ACCOUNT_DB) throw new HttpError(503, 'El servicio de amigos aún no está disponible.');
    const session = await authenticatedAccountSession(request, env);
    if (!session) throw new HttpError(401, 'Inicia sesión para continuar.');
    const { id } = session.profile;
    const db = env.ACCOUNT_DB;
    const now = Date.now();
    const url = new URL(request.url);
    const { pathname } = url;
    const origin = url.origin;
    if (pathname === roomInvitationsPath) {
      if (request.method === 'GET') {
        checkRate(id, 'read', now);
        return response({ invitations: await listRoomInvitations(db, id, origin, now) });
      }
      if (request.method === 'POST') {
        checkRate(id, 'change', now);
        const { accountId, roomCode } = await readObject(request);
        await sendRoomInvitation(env, id, otherAccount(accountId, id), roomCode, now);
        return response({ ok: true });
      }
    }
    if (pathname.startsWith(`${roomInvitationsPath}/`) && request.method === 'DELETE') {
      checkRate(id, 'change', now);
      const invitationId = pathname.slice(roomInvitationsPath.length + 1);
      if (!accountIdPattern.test(invitationId)) throw new HttpError(400, 'La invitación no es válida.');
      await dismissRoomInvitation(db, id, invitationId.toLowerCase());
      return response({ ok: true });
    }
    if (request.method === 'GET') {
      if (pathname === friendsPath) {
        checkRate(id, 'read', now);
        return await listFriends(db, id, origin, now);
      }
      if (pathname === '/v1/social/requests') {
        checkRate(id, 'read', now);
        return await listRequests(db, id, origin);
      }
      if (pathname === '/v1/social/search') {
        checkRate(id, 'search', now);
        return await searchAccounts(db, id, origin, url.searchParams.get('q'));
      }
    }
    if (pathname.startsWith(`${friendsPath}/`) && request.method === 'DELETE') {
      checkRate(id, 'change', now);
      return await removeFriend(db, id, pathname.slice(friendsPath.length + 1));
    }
    if (pathname === '/v1/social/requests' && request.method === 'POST') {
      checkRate(id, 'change', now);
      const { accountId } = await readObject(request);
      return await sendRequest(db, id, accountId, now);
    }
    if (pathname.startsWith('/v1/social/requests/') && request.method === 'PATCH') {
      checkRate(id, 'change', now);
      const { action } = await readObject(request);
      return await changeRequest(db, id, pathname.slice('/v1/social/requests/'.length), action, now);
    }
    if (pathname === '/v1/social/presence' && request.method === 'POST') {
      checkRate(id, 'presence', now);
      const { status, roomCode } = await readObject(request);
      return await updatePresence(db, session.tokenHash, status, roomCode, now);
    }
    throw new HttpError(404, 'Ruta no encontrada.');
  } catch (error) {
    if (error instanceof HttpError) return response({ message: error.message }, error.status);
    return response({ message: 'El servicio de amigos no pudo completar la solicitud.' }, 503);
  }
}
