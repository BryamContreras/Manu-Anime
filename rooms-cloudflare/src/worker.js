import { authenticatedProfile, handleAuthRequest, HttpError, isAuthPath } from './auth.js';
import { newRoomCode, roomCodePattern } from './room-code.js';
import { friendRoomCandidates, handleSocialRequest } from './social.js';

export { Room } from './room.js';

const actionHeader = 'X-Manu-Room-Action';
const codeHeader = 'X-Manu-Room-Code';
const friendHeader = 'X-Manu-Room-Friend';
const profileHeader = 'X-Manu-Room-Profile';
const countryHeader = 'X-Manu-Room-Country';
const attemptsByAddress = new Map();
const maxTrackedAddresses = 2048;
const attemptWindowMs = 60_000;
let nextPruneAt = 0;

function exceedsAttemptLimit(request, action) {
  const address = request.headers.get('CF-Connecting-IP');
  if (address === null) return false;

  // Keep a short-lived, per-isolate limit without a database or extra binding.
  // Separate creates from reconnects so users behind one router can rejoin together.
  const now = Date.now();
  if (now >= nextPruneAt) {
    for (const [key, entry] of attemptsByAddress) {
      if (entry.expiresAt <= now) attemptsByAddress.delete(key);
    }
    nextPruneAt = now + 1_000;
  }
  let attempts = attemptsByAddress.get(address);
  if (attempts === undefined || attempts.expiresAt <= now) {
    if (attempts === undefined && attemptsByAddress.size >= maxTrackedAddresses) return true;
    attempts = { expiresAt: now + attemptWindowMs, creates: 0, connections: 0 };
    attemptsByAddress.set(address, attempts);
  }
  if (action === 'create') return ++attempts.creates > 12;
  return ++attempts.connections > 120;
}

function forward(request, env, action, code, profile, friendId) {
  const headers = new Headers(request.headers);
  headers.set(actionHeader, action);
  headers.set(codeHeader, code);
  headers.delete('Authorization');
  headers.delete(friendHeader);
  if (friendId) headers.set(friendHeader, friendId);
  headers.delete(profileHeader);
  headers.delete(countryHeader);
  headers.set(profileHeader, encodeURIComponent(JSON.stringify(profile)));
  const country = request.cf?.country;
  if (typeof country === 'string' && /^[A-Z]{2}$/.test(country) && country !== 'XX') {
    headers.set(countryHeader, country);
  }
  const room = env.ROOM.get(env.ROOM.idFromName(code));
  return room.fetch(new Request(request, { headers }));
}

async function joinFriend(request, env, profile) {
  try {
    const { friendId, codes } = await friendRoomCandidates(
      env.ACCOUNT_DB, profile.id, request.headers.get(friendHeader), Date.now(),
    );
    let roomIsPrivate = false;
    for (const code of codes) {
      const response = await forward(request, env, 'join_friend', code, profile, friendId);
      if (response.status !== 404 && response.status !== 403) return response;
      roomIsPrivate ||= response.status === 403;
      await response.body?.cancel();
    }
    return roomIsPrivate
      ? new Response('Necesitas una invitación para entrar a esta sala privada.', { status: 403 })
      : new Response('Tu amigo ya no está en una sala activa.', { status: 404 });
  } catch (error) {
    if (error instanceof HttpError) return new Response(error.message, { status: error.status });
    return new Response('No se pudo encontrar la sala de tu amigo.', { status: 503 });
  }
}

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
    if (pathname === '/health' && request.method === 'GET') {
      return Response.json({ status: 'ok' }, { headers: { 'Cache-Control': 'no-store' } });
    }
    if (isAuthPath(pathname)) return handleAuthRequest(request, env);
    if (pathname.startsWith('/v1/social/')) return handleSocialRequest(request, env);
    if (pathname !== '/v1/rooms') return new Response(null, { status: 404 });
    if (request.method !== 'GET' || request.headers.get('Upgrade')?.toLowerCase() !== 'websocket') {
      return new Response('La ruta de salas requiere WebSocket.', { status: 426 });
    }

    const action = request.headers.get(actionHeader);
    const code = request.headers.get(codeHeader) ?? '';
    if (!['create', 'join', 'resume', 'join_friend'].includes(action) ||
        ((action === 'join' || action === 'resume') && !roomCodePattern.test(code))) {
      return new Response('Solicitud de sala no válida.', { status: 400 });
    }
    if (exceedsAttemptLimit(request, action)) {
      return new Response('Demasiados intentos. Espera un minuto para volver a conectar.', {
        status: 429,
        headers: { 'Retry-After': '60' },
      });
    }
    const hasAuthorization = request.headers.has('Authorization');
    let profile;
    try {
      profile = hasAuthorization ? await authenticatedProfile(request, env) : null;
    } catch {
      return new Response('El servicio de cuentas no está disponible.', { status: 503 });
    }
    if (action === 'create' && (!hasAuthorization || (profile && profile.tier !== 'premium'))) {
      return new Response('Solo las cuentas Premium pueden crear salas.', {
        status: 403,
        headers: { 'Cache-Control': 'no-store' },
      });
    }
    if (!profile) {
      const error = hasAuthorization
        ? 'Tu sesión ya no es válida.'
        : 'Inicia sesión para entrar a una sala.';
      return new Response(error, { status: 401, headers: { 'Cache-Control': 'no-store' } });
    }
    if (action === 'join_friend') return joinFriend(request, env, profile);
    if (action !== 'create') return forward(request, env, action, code, profile);

    for (let attempt = 0; attempt < 4; attempt++) {
      const response = await forward(request, env, action, newRoomCode(), profile);
      if (response.status !== 409) return response;
      await response.body?.cancel();
    }
    return new Response('El servicio de salas está ocupado. Inténtalo de nuevo.', { status: 503 });
  },
};
