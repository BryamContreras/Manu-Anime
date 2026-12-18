import { DurableObject } from 'cloudflare:workers';
import { roomCodePattern } from './room-code.js';

const tokenPattern = /^[\w-]{43}$/;
const chatIdPattern = /^[1-9][0-9]{0,15}$/;
const memberLimit = 12;
const banLimit = 256;
const historyLimit = 32;
const quoteCacheLimit = 60 - historyLimit;
const quoteTextLimit = 160;
const pendingLimit = 12;
const handshakeLimitMs = 12_000;
const defaultGraceMs = 90_000;
const defaultWatchdogMs = 30 * 60_000;
const rateWindowMs = 10_000;
const rateLimit = 60;
const chatIntervalMs = 450;
const maxFrameBytes = 4096;
const maxBufferBytes = 128 * 1024;
const encoder = new TextEncoder();
const countryHeader = 'X-Manu-Room-Country';

const messages = {
  authentication_required: 'Inicia sesión para entrar a una sala.',
  premium_required: 'Solo las cuentas Premium pueden crear salas.',
  participant_not_found: 'Ese participante ya no está en la sala.',
  invalid_request: 'La sala recibió una solicitud no válida.',
  room_not_found: 'No se encontró una sala activa con ese código.',
  friend_room_not_found: 'Tu amigo ya no está en una sala activa.',
  room_private: 'Necesitas una invitación para entrar a esta sala privada.',
  service_unavailable: 'No se pudo confirmar el acceso a esta sala.',
  room_full: 'La sala ya alcanzó el máximo de participantes.',
  room_banned: 'El anfitrión bloqueó el acceso de tu cuenta a esta sala.',
  ban_requires_account: 'Solo se puede banear a participantes con una cuenta.',
  cannot_ban_self: 'No puedes banear tu propia cuenta.',
  ban_limit: 'La sala alcanzó el máximo de cuentas baneadas.',
  invalid_session: 'La sesión de esta sala ya no está disponible.',
  forbidden: 'Solo el anfitrión puede realizar esa acción.',
  rate_limited: 'Espera un momento antes de enviar otro mensaje.',
};

function cleanString(value, maxLength, invalidCharacters, allowEmpty = false) {
  if (typeof value !== 'string') return null;
  const text = value.trim();
  if ((!allowEmpty && text.length === 0) || invalidCharacters.test(text)) return null;
  return [...text].length <= maxLength ? text : null;
}

function chatQuote(original) {
  let { text } = original;
  if (text.length > quoteTextLimit) {
    const characters = [...text];
    if (characters.length > quoteTextLimit) {
      text = `${characters.slice(0, quoteTextLimit - 1).join('')}…`;
    }
  }
  return { id: original.id, name: original.name, text };
}

function quoteMessage(room, id) {
  const original = room.messages.findLast((message) => message.id === id);
  if (original) return original.kind ? undefined : chatQuote(original);
  return room.recentQuotes?.findLast((quote) => quote.id === id);
}

function rememberMessage(room, message) {
  room.messages.push(message);
  if (room.messages.length <= historyLimit) return;
  const oldest = room.messages.shift();
  if (oldest.kind) return;
  const quotes = (room.recentQuotes ??= []);
  quotes.push(chatQuote(oldest));
  if (quotes.length > quoteCacheLimit) quotes.shift();
}

function readCountry(value) {
  if (typeof value !== 'string') return null;
  const country = value.toUpperCase();
  return /^[A-Z]{2}$/.test(country) && country !== 'XX' ? country : null;
}

function readProfile(header) {
  if (header === null) return null;
  const profile = JSON.parse(decodeURIComponent(header));
  const id = cleanString(profile?.id, 128, /\p{Cc}/u);
  const name = cleanString(profile?.name, 30, /\p{Cc}/u);
  if (!id || !name) throw new Error('Invalid profile');
  const avatar = typeof profile.avatarUrl === 'string' && profile.avatarUrl.length <= 2048
    ? URL.parse(profile.avatarUrl)
    : null;
  const avatarUrl = avatar?.protocol === 'https:' && !avatar.username && !avatar.password
    ? avatar.href
    : null;
  const tier = profile.tier === 'premium' ? 'premium' : 'standard';
  return { id, name, avatarUrl, tier };
}

function makeMember(peer, role) {
  return {
    publicId: crypto.randomUUID(),
    accountId: peer.profile.id,
    avatarUrl: peer.profile.avatarUrl,
    tier: peer.profile.tier,
    country: peer.country ?? null,
    name: peer.profile.name,
    role,
    peerId: peer.id,
    disconnectedAt: null,
    lastChatAt: 0,
  };
}

function chatMessage(room, member, text, now, metadata = {}) {
  return {
    id: String(++room.messageId), name: member.name, text, sentAtMs: now, role: member.role,
    senderId: member.publicId ?? member.peerId,
    avatarUrl: member.avatarUrl ?? null, authenticated: !!member.accountId,
    country: member.country ?? null,
    ...(member.tier === 'premium' ? { tier: 'premium' } : {}),
    ...metadata,
  };
}

function cleanPlayback(value) {
  const media = value.media;
  if (
    !media ||
    !Number.isSafeInteger(media.animeId) || media.animeId < 1 ||
    !Number.isSafeInteger(media.episode) || media.episode < 1 ||
    !Number.isSafeInteger(value.positionMs) || value.positionMs < 0 ||
    typeof value.playing !== 'boolean'
  ) return null;

  const sourceId = cleanString(media.sourceId, 180, /:\/\/|\p{Cc}/u, true);
  const language = cleanString(media.language, 80, /\p{Cc}/u, true);
  if (sourceId === null || language === null) return null;
  return {
    media: { animeId: media.animeId, episode: media.episode, sourceId, language },
    positionMs: value.positionMs,
    playing: value.playing,
  };
}

function parseMessage(frame) {
  if (typeof frame !== 'string' || frame.length > maxFrameBytes ||
      encoder.encode(frame).byteLength > maxFrameBytes) return null;
  try {
    const message = JSON.parse(frame);
    return message && typeof message === 'object' && !Array.isArray(message) ? message : null;
  } catch {
    return null;
  }
}

function makeToken() {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function send(socket, event) {
  sendFrame(socket, JSON.stringify(event));
}

function sendFrame(socket, frame) {
  if (socket.readyState !== WebSocket.OPEN) return;
  if (socket.bufferedAmount > maxBufferBytes) {
    socket.close(1008, 'Recepción lenta');
    return;
  }
  try {
    socket.send(frame);
  } catch {
    // The link can close between the state check and the send.
  }
}

function sendError(socket, code, operation) {
  send(socket, { type: 'error', code, message: messages[code], operation });
}

function retire(socket, code = 1000) {
  socket.serializeAttachment(null);
  if (socket.readyState !== WebSocket.CLOSED) socket.close(code);
}

export class Room extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    const grace = Number(env.ROOM_DISCONNECT_GRACE_MS);
    this.graceMs = Number.isSafeInteger(grace) && grace > 0 ? grace : defaultGraceMs;
    const watchdog = Number(env.ROOM_WATCHDOG_MS);
    this.watchdogMs = Number.isSafeInteger(watchdog) && watchdog > 0 ? watchdog : defaultWatchdogMs;
    ctx.blockConcurrencyWhile(async () => {
      this.room = (await ctx.storage.get('room')) ?? null;
      this.alarmAt = await ctx.storage.getAlarm();
      this.watchdogAt = this.room ? this.alarmAt : null;
    });
  }

  async fetch(request) {
    if (request.method === 'POST' && new URL(request.url).pathname === '/authorize-invitation') {
      return this.authorizeInvitation(request);
    }
    const intent = request.headers.get('X-Manu-Room-Action');
    const code = request.headers.get('X-Manu-Room-Code') ?? '';
    if (!roomCodePattern.test(code) || !['create', 'join', 'resume', 'join_friend'].includes(intent)) {
      return new Response(messages.invalid_request, { status: 400 });
    }
    if (request.method !== 'GET' || request.headers.get('Upgrade')?.toLowerCase() !== 'websocket') {
      return new Response('Se requiere una conexión WebSocket.', { status: 426 });
    }
    let profile;
    const country = readCountry(request.headers.get(countryHeader));
    try {
      profile = readProfile(request.headers.get('X-Manu-Room-Profile'));
    } catch {
      return new Response(messages.invalid_session, { status: 401 });
    }
    if (!profile) return new Response(messages.authentication_required, { status: 401 });

    const now = Date.now();
    await this.expire(now);
    if (intent !== 'create' && this.room?.code !== code) {
      return new Response(messages.room_not_found, { status: 404 });
    }
    const friendId = intent === 'join_friend' ? request.headers.get('X-Manu-Room-Friend') : null;
    if (intent === 'join_friend') {
      const error = await this.friendJoinError(friendId, profile.id);
      if (error) {
        const status = { friend_room_not_found: 404, room_private: 403, service_unavailable: 503 }[error];
        return new Response(messages[error], { status });
      }
    }
    const pending = this.pending();
    if (intent === 'create' && (this.room || pending.some(({ peer }) => peer.intent === 'create'))) {
      return new Response('El código ya está reservado.', { status: 409 });
    }
    if (pending.length >= pendingLimit) {
      return new Response(messages.rate_limited, { status: 429 });
    }

    const [client, socket] = Object.values(new WebSocketPair());
    this.ctx.acceptWebSocket(socket);
    socket.serializeAttachment({
      id: crypto.randomUUID(), code, intent, profile, friendId, country, deadline: Date.now() + handshakeLimitMs,
      rateStartedAt: now, rateCount: 0,
    });
    await this.schedule();
    return new Response(null, { status: 101, webSocket: client });
  }

  async authorizeInvitation(request) {
    // Only the Worker can call this route after authenticating the account.
    const { senderId, recipientId, code } = await request.json();
    await this.expire(Date.now());
    if (this.room?.code !== code) {
      return new Response(messages.room_not_found, { status: 404 });
    }
    const connected = this.active();
    if (!connected.some(({ member }) => member.accountId === senderId)) {
      return new Response('Abre esta sala para poder invitar a un amigo.', { status: 403 });
    }
    if (this.room.bannedAccounts?.includes(recipientId)) {
      return new Response('Esta cuenta está baneada de la sala.', { status: 403 });
    }
    if (connected.some(({ member }) => member.accountId === recipientId)) {
      return new Response('Esta persona ya está en la sala.', { status: 409 });
    }
    return new Response(null, { status: 204 });
  }

  async friendJoinError(friendId, accountId) {
    const room = this.room;
    const friendIsConnected = () => this.active().some(({ member }) => member.accountId === friendId);
    if (!room || !friendId || !friendIsConnected()) return 'friend_room_not_found';
    if (room.isPublic === true) return null;

    let invitation;
    try {
      invitation = await this.env.ACCOUNT_DB.prepare(`SELECT expires_at FROM room_invitations
        WHERE recipient_id = ?1 AND room_code = ?2`).bind(accountId, room.code).first();
    } catch {
      return 'service_unavailable';
    }
    if (this.room !== room || !friendIsConnected()) return 'friend_room_not_found';
    return room.isPublic === true || invitation?.expires_at > Date.now() ? null : 'room_private';
  }

  pending() {
    return this.ctx.getWebSockets().flatMap((socket) => {
      const peer = socket.deserializeAttachment();
      return peer?.deadline ? [{ socket, peer }] : [];
    });
  }

  active() {
    if (!this.room) return [];
    return this.ctx.getWebSockets().flatMap((socket) => {
      const peer = socket.deserializeAttachment();
      if (!peer?.token || socket.readyState !== WebSocket.OPEN) return [];
      const member = this.room.members[peer.token];
      return member?.accountId && member.peerId === peer.id ? [{ socket, member, peer }] : [];
    });
  }

  presence() {
    const active = this.active();
    return {
      type: 'presence',
      members: active.length,
      hostConnected: active.some(({ member }) => member.role === 'host'),
      participants: active
        .map(({ member }) => ({
          id: member.publicId ?? member.peerId,
          name: member.name,
          role: member.role,
          avatarUrl: member.avatarUrl ?? null,
          country: member.country ?? null,
          authenticated: !!member.accountId,
          ...(member.tier === 'premium' ? { tier: 'premium' } : {}),
        }))
        .sort((left, right) => Number(right.role === 'host') - Number(left.role === 'host') ||
          left.id.localeCompare(right.id)),
    };
  }

  broadcast(event, except = null) {
    const frame = JSON.stringify(event);
    for (const { socket } of this.active()) {
      if (socket !== except) sendFrame(socket, frame);
    }
  }

  hasAccount(accountId) {
    return Object.values(this.room.members).some((member) => member.accountId === accountId);
  }

  membershipNotice(member, kind, now) {
    const text = kind === 'join' ? 'Se ha unido' : 'Se ha ido';
    const message = chatMessage(this.room, member, text, now, { kind });
    rememberMessage(this.room, message);
    return { type: 'message', message };
  }

  async schedule() {
    const deadlines = this.pending().map(({ peer }) => peer.deadline);
    for (const member of Object.values(this.room?.members ?? {})) {
      if (member.disconnectedAt !== null) deadlines.push(member.disconnectedAt + this.graceMs);
    }
    if (this.room) {
      this.watchdogAt ??= Date.now() + this.watchdogMs;
      deadlines.push(this.watchdogAt);
    }
    const next = deadlines.length ? Math.min(...deadlines) : null;
    if (next === this.alarmAt) return;
    if (next === null) await this.ctx.storage.deleteAlarm();
    else await this.ctx.storage.setAlarm(next);
    this.alarmAt = next;
  }

  async expire(now, reconcileSockets = false) {
    for (const { socket, peer } of this.pending()) {
      if (peer.deadline <= now) retire(socket, 1008);
    }
    const activePeers = reconcileSockets && this.room
      ? new Set(this.active().map(({ peer }) => peer.id))
      : null;
    let changed = false;
    let presenceChanged = false;
    let paused = false;
    const notices = [];
    for (const [token, member] of Object.entries(this.room?.members ?? {})) {
      // A runtime shutdown can lose a socket without leaving a close event for this instance.
      if (activePeers && member.peerId !== null && !activePeers.has(member.peerId)) {
        member.peerId = null;
        member.disconnectedAt = now;
        changed = presenceChanged = true;
        if (member.role === 'host') paused = this.pausePlayback(now);
      }
      if (member.disconnectedAt === null || now - member.disconnectedAt < this.graceMs) continue;
      if (member.role === 'host') {
        await this.closeRoom('La sala se cerró porque el anfitrión perdió la conexión.');
        return;
      }
      delete this.room.members[token];
      changed = true;
      if (member.accountId && !this.hasAccount(member.accountId)) {
        notices.push(this.membershipNotice(member, 'leave', now));
      }
    }
    if (changed) await this.ctx.storage.put('room', this.room);
    await this.schedule();
    if (paused) this.broadcast({ type: 'state', state: this.room.state, serverTimeMs: now });
    if (presenceChanged) this.broadcast(this.presence());
    for (const notice of notices) this.broadcast(notice);
  }

  async alarm() {
    const now = Date.now();
    this.alarmAt = null;
    if (this.watchdogAt !== null && this.watchdogAt <= now) this.watchdogAt = null;
    await this.expire(now, true);
  }

  async closeRoom(message) {
    await this.ctx.storage.deleteAll();
    this.room = null;
    // Compatibility dates from 2026-02-24 also delete any alarm in deleteAll().
    this.alarmAt = null;
    this.watchdogAt = null;
    for (const socket of this.ctx.getWebSockets()) {
      send(socket, { type: 'ended', message });
      retire(socket);
    }
  }

  async handshake(socket, peer, action, now) {
    if (peer.intent !== action.type || peer.deadline <= now) return 'invalid_request';
    if (!peer.profile) return 'authentication_required';

    let token;
    let member;
    let arrival;
    if (action.type === 'create') {
      if (peer.profile.tier !== 'premium') return 'premium_required';
      const playback = cleanPlayback(action);
      if (!playback || this.room) return 'invalid_request';
      token = makeToken();
      member = makeMember(peer, 'host');
      this.room = {
        code: peer.code, isPublic: false, members: { [token]: member }, messages: [], messageId: 0,
        state: { ...playback, revision: 1, updatedAtMs: now },
      };
      arrival = this.membershipNotice(member, 'join', now);
    } else {
      if (action.type === 'join_friend') {
        if (action.friendId !== peer.friendId) return 'invalid_request';
        const error = await this.friendJoinError(peer.friendId, peer.profile.id);
        if (error) return error;
        if (Date.now() >= peer.deadline || !socket.deserializeAttachment()) return 'invalid_request';
      } else {
        const code = typeof action.code === 'string' ? action.code.trim().toUpperCase() : '';
        if (code !== peer.code) return 'invalid_request';
      }
      if (this.room?.code !== peer.code) return 'room_not_found';
      if (this.room.bannedAccounts?.includes(peer.profile.id)) return 'room_banned';
      if (action.type === 'resume') {
        token = action.resumeToken;
        if (typeof token !== 'string' || !tokenPattern.test(token)) return 'invalid_session';
        member = this.room.members[token];
        if (!member || member.accountId !== peer.profile.id) {
          return 'invalid_session';
        }
        const previous = this.active().find(({ peer: activePeer }) => activePeer.token === token);
        member.publicId ??= crypto.randomUUID();
        member.name = peer.profile.name;
        member.avatarUrl = peer.profile.avatarUrl;
        member.tier = peer.profile.tier;
        member.country = peer.country ?? null;
        member.peerId = peer.id;
        member.disconnectedAt = null;
        if (previous) {
          send(previous.socket, { type: 'ended', message: 'La sesión se retomó en otra conexión.' });
          retire(previous.socket);
        }
      } else {
        if (Object.keys(this.room.members).length >= memberLimit) return 'room_full';
        const alreadyPresent = this.hasAccount(peer.profile.id);
        token = makeToken();
        member = makeMember(peer, 'guest');
        this.room.members[token] = member;
        if (!alreadyPresent) arrival = this.membershipNotice(member, 'join', now);
      }
    }

    socket.serializeAttachment({ ...peer, profile: null, friendId: null, token, intent: null, deadline: null, handshaking: null });
    await this.ctx.storage.put('room', this.room);
    await this.schedule();
    const { members, hostConnected, participants } = this.presence();
    send(socket, {
      type: 'room', code: this.room.code, isPublic: this.room.isPublic === true, role: member.role, resumeToken: token,
      participantId: member.publicId ?? member.peerId,
      state: this.room.state, serverTimeMs: now, members, hostConnected, participants,
      messages: this.room.messages,
    });
    this.broadcast({ type: 'presence', members, hostConnected, participants });
    if (arrival) this.broadcast(arrival, socket);
    return null;
  }

  async disconnect(socket, permanent) {
    const peer = socket.deserializeAttachment();
    if (!peer) return;
    const member = peer.token && this.room?.members[peer.token];
    if (permanent && member?.role === 'host' && member.peerId === peer.id) {
      await this.closeRoom('El anfitrión cerró la sala.');
      return;
    }
    retire(socket);
    if (!member || member.peerId !== peer.id) {
      await this.schedule();
      return;
    }
    const now = Date.now();
    let departure;
    member.peerId = null;
    member.disconnectedAt = now;
    if (permanent) {
      delete this.room.members[peer.token];
      if (member.accountId && !this.hasAccount(member.accountId)) {
        departure = this.membershipNotice(member, 'leave', now);
      }
    }
    const paused = member.role === 'host' && this.pausePlayback(now);
    await this.ctx.storage.put('room', this.room);
    await this.schedule();
    if (paused) this.broadcast({ type: 'state', state: this.room.state, serverTimeMs: now });
    this.broadcast(this.presence());
    if (departure) this.broadcast(departure);
  }

  pausePlayback(now) {
    if (!this.room.state.playing) return false;
    const { media, positionMs, updatedAtMs, revision } = this.room.state;
    this.room.state = {
      media, positionMs: Math.min(Number.MAX_SAFE_INTEGER, positionMs + Math.max(0, now - updatedAtMs)),
      playing: false, revision: revision + 1, updatedAtMs: now,
    };
    return true;
  }

  async webSocketMessage(socket, frame) {
    const peer = socket.deserializeAttachment();
    if (!peer) return;
    const now = Date.now();
    if (now - peer.rateStartedAt >= rateWindowMs) {
      peer.rateStartedAt = now;
      peer.rateCount = 0;
    }
    if (++peer.rateCount > rateLimit) {
      sendError(socket, 'rate_limited');
      await this.disconnect(socket, false);
      return;
    }
    socket.serializeAttachment(peer);
    const action = parseMessage(frame);
    if (!action) {
      sendError(socket, 'invalid_request');
      return;
    }
    if (action.type === 'ping' && Number.isSafeInteger(action.sentAtMs)) {
      send(socket, { type: 'pong', sentAtMs: action.sentAtMs, serverTimeMs: now });
      return;
    }
    if (peer.deadline) {
      if (peer.handshaking) return;
      socket.serializeAttachment({ ...peer, handshaking: true });
      await this.expire(now);
      if (!socket.deserializeAttachment()) return;
      const error = await this.handshake(socket, peer, action, now);
      if (error) {
        sendError(socket, error);
        retire(socket, 1008);
        await this.schedule();
      }
      return;
    }

    const member = this.room?.members[peer.token];
    if (!member || member.peerId !== peer.id) {
      retire(socket, 1008);
      return;
    }
    if (!member.accountId) {
      send(socket, { type: 'ended', message: messages.authentication_required });
      await this.disconnect(socket, true);
      return;
    }
    switch (action.type) {
    case 'visibility': {
      if (member.role !== 'host') {
        sendError(socket, 'forbidden', 'visibility');
        return;
      }
      const { isPublic } = action;
      if (typeof isPublic !== 'boolean') {
        sendError(socket, 'invalid_request', 'visibility');
        return;
      }
      const event = { type: 'visibility', isPublic };
      if ((this.room.isPublic === true) === isPublic) {
        send(socket, event);
        return;
      }
      this.room.isPublic = isPublic;
      await this.ctx.storage.put('room', this.room);
      this.broadcast(event);
      break;
    }
    case 'state': {
      if (member.role !== 'host') {
        sendError(socket, 'forbidden');
        return;
      }
      const playback = cleanPlayback(action);
      if (!playback) {
        sendError(socket, 'invalid_request');
        return;
      }
      this.room.state = { ...playback, revision: this.room.state.revision + 1, updatedAtMs: now };
      await this.ctx.storage.put('room', this.room);
      this.broadcast({ type: 'state', state: this.room.state, serverTimeMs: now });
      break;
    }
    case 'chat': {
      const text = cleanString(action.text, 400, /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/u);
      const { replyToId } = action;
      if (!text || (replyToId !== undefined &&
          (typeof replyToId !== 'string' || !chatIdPattern.test(replyToId)))) {
        sendError(socket, 'invalid_request');
        return;
      }
      if (now - member.lastChatAt < chatIntervalMs) {
        sendError(socket, 'rate_limited');
        return;
      }
      const replyTo = replyToId === undefined ? undefined : quoteMessage(this.room, replyToId);
      member.lastChatAt = now;
      const message = chatMessage(this.room, member, text, now, replyTo ? { replyTo } : {});
      rememberMessage(this.room, message);
      await this.ctx.storage.put('room', this.room);
      this.broadcast({ type: 'message', message });
      break;
    }
    case 'promote':
    case 'kick':
    case 'ban': {
      if (member.role !== 'host') {
        sendError(socket, 'forbidden');
        return;
      }
      const participantId = cleanString(action.participantId, 128, /\p{Cc}/u);
      if (!participantId) {
        sendError(socket, 'invalid_request');
        return;
      }
      const connected = this.active();
      const target = connected.find(({ member: candidate }) =>
        (candidate.publicId ?? candidate.peerId) === participantId &&
        candidate !== member);
      if (!target) {
        sendError(socket, 'participant_not_found');
        return;
      }
      if (action.type === 'promote') {
        member.role = 'guest';
        target.member.role = 'host';
        await this.ctx.storage.put('room', this.room);
        this.broadcast(this.presence());
      } else {
        const ban = action.type === 'ban';
        const accountId = target.member.accountId;
        if (ban) {
          if (!accountId) {
            sendError(socket, 'ban_requires_account');
            return;
          }
          if (accountId === member.accountId) {
            sendError(socket, 'cannot_ban_self');
            return;
          }
          const bannedAccounts = (this.room.bannedAccounts ??= []);
          if (bannedAccounts.length >= banLimit) {
            sendError(socket, 'ban_limit');
            return;
          }
          bannedAccounts.push(accountId);
        }
        for (const [token, candidate] of Object.entries(this.room.members)) {
          if (ban ? candidate.accountId === accountId : token === target.peer.token) {
            delete this.room.members[token];
          }
        }
        const departure = accountId && !this.hasAccount(accountId)
          ? this.membershipNotice(target.member, 'leave', now)
          : null;
        await this.ctx.storage.put('room', this.room);
        for (const removed of ban ? connected.filter(({ member }) => member.accountId === accountId) : [target]) {
          send(removed.socket, {
            type: 'removed',
            message: ban ? messages.room_banned : 'El anfitrión te expulsó de la sala.',
          });
          retire(removed.socket, 4003);
        }
        await this.schedule();
        this.broadcast(this.presence());
        if (departure) this.broadcast(departure);
      }
      break;
    }
    case 'leave':
      await this.disconnect(socket, true);
      break;
    default:
      sendError(socket, 'invalid_request');
    }
  }

  async webSocketClose(socket) {
    await this.disconnect(socket, false);
  }

  async webSocketError(socket) {
    await this.disconnect(socket, false);
  }
}
