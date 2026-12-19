import { createRemoteJWKSet, jwtVerify } from 'jose';

import { sanitizeAvatar } from './account-avatar.js';

const alphabet = /^[A-Za-z0-9_-]{43}$/;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const authorizationEndpoint = 'https://accounts.google.com/o/oauth2/v2/auth';
const tokenEndpoint = 'https://oauth2.googleapis.com/token';
const keys = createRemoteJWKSet(new URL('https://www.googleapis.com/oauth2/v3/certs'), {
  timeoutDuration: 5000,
});
const callbackPath = '/v1/auth/google/callback';
const loginTime = 5 * 60 * 1000;
const sessionTime = 30 * 24 * 60 * 60 * 1000;
const avatarLimit = 128 * 1024;
const requestLimits = new Map();
const encoder = new TextEncoder();

export class HttpError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

function encoded(bytes) {
  return btoa(String.fromCharCode(...bytes)).replace(/=/g, '').replace(/\+/g, '-').replace(/\//g, '_');
}

const randomToken = () => encoded(crypto.getRandomValues(new Uint8Array(32)));
const hash = async (text) => encoded(new Uint8Array(await crypto.subtle.digest('SHA-256', encoder.encode(text))));

function response(body, status = 200) {
  return Response.json(body, { status, headers: { 'Cache-Control': 'no-store' } });
}

function canonicalOrigin(env) {
  try {
    const url = new URL(env.AUTH_ORIGIN);
    return url.protocol === 'https:' && url.origin === env.AUTH_ORIGIN ? url.origin : null;
  } catch {
    return null;
  }
}

function available(env, origin) {
  return Boolean(origin && env.ACCOUNT_DB && env.GOOGLE_CLIENT_ID && env.GOOGLE_CLIENT_SECRET);
}

function bearer(request) {
  const token = request.headers.get('Authorization')?.match(/^Bearer ([A-Za-z0-9_-]{43})$/i)?.[1];
  return token ?? null;
}

function displayName(value) {
  if (typeof value !== 'string') return null;
  const name = value.trim();
  return name && !/[\p{Cc}\p{Cf}]/u.test(name) && [...name].length <= 30 ? name : null;
}

function defaultName(value) {
  if (typeof value !== 'string') return 'Usuario de Manu Anime';
  const limited = [...value.replace(/[\p{Cc}\p{Cf}]/gu, '').trim()].slice(0, 30).join('');
  return displayName(limited) || 'Usuario de Manu Anime';
}

function googleAvatar(value) {
  if (typeof value !== 'string' || value.length > 512) return null;
  try {
    const url = new URL(value);
    if (url.protocol !== 'https:' || url.port || url.username || url.password ||
        !url.hostname.endsWith('.googleusercontent.com')) return null;
    return url.href;
  } catch {
    return null;
  }
}

function verifiedGoogleEmail(payload) {
  if (payload.email_verified !== true || typeof payload.email !== 'string') return null;
  const email = payload.email.trim();
  return email.length <= 254 && /^[^@\s\p{C}]+@[^@\s\p{C}]+\.[^@\s\p{C}]+$/u.test(email)
    ? email
    : null;
}

export function profileFor(row, origin) {
  return {
    id: row.id,
    name: row.display_name,
    tier: row.tier === 'premium' ? 'premium' : 'standard',
    avatarUrl: row.avatar_version
      ? `${origin}/v1/avatars/${row.id}?v=${row.avatar_version}`
      : row.google_avatar,
  };
}

async function readBytes(request, limit) {
  const length = Number(request.headers.get('Content-Length'));
  if (length > limit) throw new HttpError(413, 'El archivo supera el tamaño permitido.');
  if (!request.body) return new Uint8Array();
  const reader = request.body.getReader();
  const output = new Uint8Array(limit);
  let offset = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) return output.subarray(0, offset);
      if (offset + value.byteLength > limit) throw new HttpError(413, 'El archivo supera el tamaño permitido.');
      output.set(value, offset);
      offset += value.byteLength;
    }
  } finally {
    await reader.cancel().catch(() => {});
  }
}

export async function readObject(request) {
  const bytes = await readBytes(request, 4096);
  try {
    const result = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes));
    if (result && typeof result === 'object' && !Array.isArray(result)) return result;
  } catch {
    // Invalid input is a client error.
  }
  throw new HttpError(400, 'La solicitud no es válida.');
}

function rateLimit(request, operation, now) {
  const address = request.headers.get('CF-Connecting-IP');
  if (!address) return;
  let entry = requestLimits.get(address);
  if (!entry || entry.expiresAt <= now) {
    if (requestLimits.size >= 1024) {
      for (const [key, candidate] of requestLimits) {
        if (candidate.expiresAt <= now) requestLimits.delete(key);
      }
      if (requestLimits.size >= 1024) throw new HttpError(429, 'Inténtalo de nuevo en un minuto.');
    }
    entry = { expiresAt: now + 60_000, start: 0, poll: 0 };
    requestLimits.set(address, entry);
  }
  const limit = operation === 'start' ? 12 : 240;
  if (++entry[operation] > limit) throw new HttpError(429, 'Espera un minuto antes de intentar iniciar sesión otra vez.');
}

async function start(request, env, origin) {
  const now = Date.now();
  rateLimit(request, 'start', now);
  await readBytes(request, 4096);
  const db = env.ACCOUNT_DB;
  const id = randomToken();
  const pollToken = randomToken();
  const state = randomToken();
  const nonce = randomToken();
  const verifier = randomToken();
  const [pollTokenHash, challenge] = await Promise.all([hash(pollToken), hash(verifier)]);
  await db.batch([
    db.prepare(`DELETE FROM account_login_attempts WHERE id IN (
      SELECT id FROM account_login_attempts WHERE expires_at <= ? LIMIT 64
    )`).bind(now),
    db.prepare(`DELETE FROM account_sessions WHERE token_hash IN (
      SELECT token_hash FROM account_sessions WHERE expires_at <= ? LIMIT 64
    )`).bind(now),
    db.prepare(`INSERT INTO account_login_attempts (id, google_state, poll_token_hash, nonce, verifier, expires_at)
      VALUES (?, ?, ?, ?, ?, ?)`).bind(id, state, pollTokenHash, nonce, verifier, now + loginTime),
  ]);
  const url = new URL(authorizationEndpoint);
  url.search = new URLSearchParams({
    response_type: 'code', client_id: env.GOOGLE_CLIENT_ID, redirect_uri: origin + callbackPath,
    scope: 'openid profile email', state, nonce, code_challenge: challenge,
    code_challenge_method: 'S256', prompt: 'select_account',
  }).toString();
  return response({ attemptId: id, pollToken, authorizationUrl: url.href, expiresInSeconds: loginTime / 1000 });
}

const browserPage = (success, status = 200) => new Response(
  '<!doctype html><html lang="es"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">' +
  '<title>Manu Anime</title><main><h1>' + (success ? 'Sesión iniciada' : 'No se pudo iniciar sesión') +
  '</h1><p>' + (success ? 'Ya puedes cerrar esta página y volver a Manu Anime.' :
    'Regresa a Manu Anime para volver a intentarlo.') + '</p></main></html>',
  { status, headers: {
    'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store',
    'Content-Security-Policy': "default-src 'none'; frame-ancestors 'none'; base-uri 'none'",
    'Referrer-Policy': 'no-referrer', 'X-Content-Type-Options': 'nosniff',
  } },
);

async function googleCallback(url, env, origin) {
  const state = url.searchParams.get('state');
  if (!state || !alphabet.test(state)) return browserPage(false, 400);
  const db = env.ACCOUNT_DB;
  const attempt = await db.prepare(`UPDATE account_login_attempts SET callback_started = 1
    WHERE google_state = ? AND expires_at > ? AND callback_started = 0
    RETURNING id, nonce, verifier`).bind(state, Date.now()).first();
  if (!attempt) return browserPage(false, 400);
  try {
    const code = url.searchParams.get('code');
    if (!code || code.length > 4096 || url.searchParams.has('error')) throw new Error('Invalid authorization');
    const tokenResponse = await fetch(tokenEndpoint, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({
        grant_type: 'authorization_code', code,
        client_id: env.GOOGLE_CLIENT_ID, client_secret: env.GOOGLE_CLIENT_SECRET,
        redirect_uri: origin + callbackPath, code_verifier: attempt.verifier,
      }),
      redirect: 'manual',
      signal: AbortSignal.timeout(10000),
    });
    if (!tokenResponse.ok) throw new Error('Token exchange failed');
    const { id_token: idToken } = await tokenResponse.json();
    if (typeof idToken !== 'string' || idToken.length > 16384) throw new Error('Invalid ID token');
    const { payload } = await jwtVerify(idToken, keys, {
      issuer: ['https://accounts.google.com', 'accounts.google.com'],
      audience: env.GOOGLE_CLIENT_ID, algorithms: ['RS256'], requiredClaims: ['sub', 'exp', 'iat', 'nonce'],
      clockTolerance: 5,
    });
    if (payload.nonce !== attempt.nonce || typeof payload.sub !== 'string' ||
        !/^[\x21-\x7e]{1,255}$/.test(payload.sub) ||
        (payload.azp !== undefined && payload.azp !== env.GOOGLE_CLIENT_ID)) {
      throw new Error('Invalid identity claims');
    }
    const [, completed] = await db.batch([
      db.prepare(`INSERT INTO accounts (id, google_subject, display_name, google_avatar, google_email)
        SELECT ?, ?, ?, ?, ? WHERE EXISTS (
          SELECT 1 FROM account_login_attempts WHERE id = ? AND expires_at > ?
        ) ON CONFLICT (google_subject) DO UPDATE SET google_email = excluded.google_email
        WHERE accounts.google_email IS NOT excluded.google_email`)
        .bind(crypto.randomUUID(), payload.sub, defaultName(payload.name), googleAvatar(payload.picture),
          verifiedGoogleEmail(payload), attempt.id, Date.now()),
      db.prepare(`UPDATE account_login_attempts SET account_id = (
        SELECT id FROM accounts WHERE google_subject = ?
      ) WHERE id = ? AND expires_at > ? RETURNING account_id`).bind(payload.sub, attempt.id, Date.now()),
    ]);
    return completed.results[0]?.account_id ? browserPage(true) : browserPage(false, 400);
  } catch {
    await db.prepare('UPDATE account_login_attempts SET failed = 1 WHERE id = ?').bind(attempt.id).run();
    return browserPage(false, 400);
  }
}

async function accountRow(db, id) {
  return db.prepare('SELECT id, display_name, tier, google_avatar, avatar_version FROM accounts WHERE id = ?')
    .bind(id).first();
}

async function poll(request, env, origin) {
  const pollToken = bearer(request);
  if (!pollToken) throw new HttpError(401, 'Esta solicitud de inicio de sesión no es válida.');
  const { attemptId } = await readObject(request);
  if (typeof attemptId !== 'string' || !alphabet.test(attemptId)) throw new HttpError(400, 'La solicitud no es válida.');
  const db = env.ACCOUNT_DB;
  const now = Date.now();
  rateLimit(request, 'poll', now);
  const digest = await hash(pollToken);
  const attempt = await db.prepare(`SELECT account_id, failed FROM account_login_attempts
    WHERE id = ? AND poll_token_hash = ? AND expires_at > ?`).bind(attemptId, digest, now).first();
  if (!attempt) throw new HttpError(410, 'La solicitud de inicio de sesión venció. Inténtalo de nuevo.');
  if (attempt.failed) throw new HttpError(400, 'No se pudo completar el acceso con Google. Inténtalo de nuevo.');
  if (!attempt.account_id) return response({ status: 'pending' }, 202);

  const sessionToken = randomToken();
  const tokenHash = await hash(sessionToken);
  // Both statements commit together; the same login attempt cannot create two sessions.
  const [used] = await db.batch([
    db.prepare(`INSERT INTO account_sessions (token_hash, account_id, expires_at)
      SELECT ?, account_id, ? FROM account_login_attempts
      WHERE id = ? AND poll_token_hash = ? AND expires_at > ? AND account_id IS NOT NULL
      RETURNING account_id`).bind(tokenHash, now + sessionTime, attemptId, digest, now),
    db.prepare('DELETE FROM account_login_attempts WHERE id = ? AND poll_token_hash = ?')
      .bind(attemptId, digest),
  ]);
  if (!used.results[0]) throw new HttpError(410, 'La solicitud de inicio de sesión venció. Inténtalo de nuevo.');
  const row = await accountRow(db, used.results[0].account_id);
  if (!row) throw new HttpError(401, 'La cuenta ya no está disponible.');
  return response({ status: 'authenticated', sessionToken, profile: profileFor(row, origin) });
}

export async function authenticatedAccountSession(request, env) {
  const origin = canonicalOrigin(env);
  const token = bearer(request);
  if (!token || !origin || !env.ACCOUNT_DB || new URL(request.url).origin !== origin) return null;
  const tokenHash = await hash(token);
  const row = await env.ACCOUNT_DB.prepare(`SELECT a.id, a.display_name, a.tier, a.google_avatar, a.avatar_version
    FROM account_sessions s JOIN accounts a ON a.id = s.account_id
    WHERE s.token_hash = ? AND s.expires_at > ?`).bind(tokenHash, Date.now()).first();
  return row ? { profile: profileFor(row, origin), tokenHash } : null;
}

export async function authenticatedProfile(request, env) {
  return (await authenticatedAccountSession(request, env))?.profile ?? null;
}

export function isAuthPath(pathname) {
  return pathname.startsWith('/v1/auth/') || pathname === '/v1/account' ||
    pathname === '/v1/account/avatar' || pathname.startsWith('/v1/avatars/');
}

export async function handleAuthRequest(request, env) {
  const url = new URL(request.url);
  const { pathname } = url;
  const origin = canonicalOrigin(env);
  const configured = available(env, origin) && url.origin === origin;
  const method = request.method;
  if (pathname === '/v1/auth/status' && method === 'GET') return response({ available: configured });
  if (!configured) return response({ message: 'El inicio de sesión con Google aún no está disponible.' }, 503);
  try {
    if (pathname === '/v1/auth/start' && method === 'POST') return await start(request, env, origin);
    if (pathname === callbackPath && method === 'GET') return await googleCallback(url, env, origin);
    if (pathname === '/v1/auth/poll' && method === 'POST') return await poll(request, env, origin);
    if (pathname === '/v1/auth/session' && method === 'DELETE') {
      const token = bearer(request);
      if (token) {
        await env.ACCOUNT_DB.prepare('DELETE FROM account_sessions WHERE token_hash = ?').bind(await hash(token)).run();
      }
      return new Response(null, { status: 204, headers: { 'Cache-Control': 'no-store' } });
    }
    if (pathname.startsWith('/v1/avatars/') && method === 'GET') {
      const id = pathname.slice('/v1/avatars/'.length);
      if (!uuid.test(id)) return response({ message: 'Foto no encontrada.' }, 404);
      const photo = await env.ACCOUNT_DB.prepare('SELECT avatar, avatar_version FROM accounts WHERE id = ?')
        .bind(id).first();
      if (!photo?.avatar) return response({ message: 'Foto no encontrada.' }, 404);
      return new Response(Uint8Array.from(photo.avatar), { headers: {
        'Content-Type': 'image/png', 'X-Content-Type-Options': 'nosniff',
        'Cache-Control': 'public, max-age=300', 'Content-Security-Policy': "default-src 'none'",
        ETag: `"${photo.avatar_version}"`,
      } });
    }
    if ((pathname === '/v1/account' && ['GET', 'PATCH'].includes(method)) ||
        (pathname === '/v1/account/avatar' && method === 'PUT')) {
      const profile = await authenticatedProfile(request, env);
      if (!profile) throw new HttpError(401, 'Inicia sesión para continuar.');
      if (method === 'GET') return response({ profile });
      if (method === 'PATCH') {
        const changes = await readObject(request);
        if (Object.hasOwn(changes, 'tier')) {
          throw new HttpError(400, 'El plan de la cuenta se administra en el servidor.');
        }
        const newName = displayName(changes.name);
        if (!newName) throw new HttpError(400, 'Escribe un nombre de entre 1 y 30 caracteres.');
        await env.ACCOUNT_DB.prepare('UPDATE accounts SET display_name = ? WHERE id = ?').bind(newName, profile.id).run();
        return response({ profile: { ...profile, name: newName } });
      }
      if (request.headers.get('Content-Type') !== 'image/png') {
        throw new HttpError(415, 'Usa una foto PNG de hasta 256 píxeles por lado.');
      }
      const bytes = await sanitizeAvatar(await readBytes(request, avatarLimit));
      if (!bytes) throw new HttpError(400, 'No se pudo leer la foto. Usa una imagen PNG pequeña.');
      const version = crypto.randomUUID();
      await env.ACCOUNT_DB.prepare('UPDATE accounts SET avatar = ?, avatar_version = ? WHERE id = ?')
        .bind(bytes, version, profile.id).run();
      return response({ profile: { ...profile, avatarUrl: `${origin}/v1/avatars/${profile.id}?v=${version}` } });
    }
    return response({ message: 'Ruta no encontrada.' }, 404);
  } catch (error) {
    if (pathname === callbackPath) return browserPage(false, 500);
    if (error instanceof HttpError) return response({ message: error.message }, error.status);
    return response({ message: 'El servicio de cuentas no pudo completar la solicitud.' }, 503);
  }
}
