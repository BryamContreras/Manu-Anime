import { randomBytes, randomInt } from 'node:crypto';
import { createServer } from 'node:http';
import { WebSocket, WebSocketServer } from 'ws';

const codeAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const codePattern = new RegExp(`^[${codeAlphabet}]{8}$`);
const tokenPattern = /^[\w-]{43}$/;
const chatIdPattern = /^[1-9][0-9]{0,15}$/;
const nameLimit = 30;
const messageLimit = 400;
const historyLimit = 32;
const quoteCacheLimit = 60 - historyLimit;
const quoteTextLimit = 160;
const memberLimit = 12;
const roomLimit = 128;
const socketLimit = 256;
const socketIdleMs = 70_000;
const handshakeLimitMs = 12_000;
const rateWindowMs = 10_000;
const rateLimit = 60;
const chatIntervalMs = 450;
const maxBufferBytes = 128 * 1024;

const messages = {
  participant_not_found: 'Ese participante ya no esta en la sala.',
  invalid_request: 'La sala recibió una solicitud no válida.',
  room_not_found: 'No se encontró una sala activa con ese código.',
  room_full: 'La sala ya alcanzó el máximo de participantes.',
  invalid_session: 'La sesión de esta sala ya no está disponible.',
  forbidden: 'Solo el anfitrión puede controlar la reproducción.',
  rate_limited: 'Espera un momento antes de enviar otro mensaje.',
  service_full: 'El servicio de salas está ocupado. Inténtalo de nuevo en un momento.',
};

function cleanString(value, maxLength, invalidCharacters, allowEmpty = false) {
  if (typeof value !== 'string') return null;
  const text = value.trim();
  if ((!allowEmpty && text.length === 0) || invalidCharacters.test(text)) {
    return null;
  }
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
  return original ? chatQuote(original) : room.recentQuotes?.findLast((quote) => quote.id === id);
}

function rememberMessage(room, message) {
  room.messages.push(message);
  if (room.messages.length <= historyLimit) return;
  const quotes = (room.recentQuotes ??= []);
  quotes.push(chatQuote(room.messages.shift()));
  if (quotes.length > quoteCacheLimit) quotes.shift();
}

function cleanPlayback(value) {
  const media = value.media;
  if (
    !media ||
    !Number.isSafeInteger(media.animeId) ||
    media.animeId < 1 ||
    !Number.isSafeInteger(media.episode) ||
    media.episode < 1 ||
    !Number.isSafeInteger(value.positionMs) ||
    value.positionMs < 0 ||
    typeof value.playing !== 'boolean'
  ) {
    return null;
  }
  const sourceId = cleanString(media.sourceId, 180, /:\/\/|\p{Cc}/u, true);
  const language = cleanString(media.language, 80, /\p{Cc}/u, true);
  if (sourceId === null || language === null) return null;

  return {
    media: { animeId: media.animeId, episode: media.episode, sourceId, language },
    positionMs: value.positionMs,
    playing: value.playing,
  };
}

function send(peer, event) {
  sendFrame(peer, JSON.stringify(event));
}

function sendFrame(peer, frame) {
  const { socket } = peer;
  if (socket.readyState !== WebSocket.OPEN) return;
  if (socket.bufferedAmount > maxBufferBytes) {
    socket.terminate();
    return;
  }
  socket.send(frame);
}

function sendError(peer, code) {
  send(peer, { type: 'error', code, message: messages[code] });
}

function connectedMembers(room) {
  return [...room.members.values()].filter((member) => member.peer !== null);
}

function broadcast(room, event) {
  const frame = JSON.stringify(event);
  for (const member of connectedMembers(room)) sendFrame(member.peer, frame);
}

function presence(room) {
  const active = connectedMembers(room);
  return {
    type: 'presence',
    members: active.length,
    hostConnected: room.host.peer !== null,
    participants: active.map((member) => ({
      id: member.id,
      name: member.name,
      role: member.role,
      authenticated: false,
    })),
  };
}

export function createRoomsServer({ disconnectGraceMs = 90_000, cleanupIntervalMs = 5_000 } = {}) {
  const rooms = new Map();
  const peers = new Set();
  let closing = false;
  const server = createServer((request, response) => {
    if (request.method !== 'GET' || request.url !== '/health') {
      response.writeHead(404).end();
      return;
    }
    response.writeHead(closing ? 503 : 200, {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
    }).end(JSON.stringify({ status: closing ? 'stopping' : 'ok' }));
  });
  const webSockets = new WebSocketServer({ noServer: true, maxPayload: 4096 });

  function newCode() {
    let code;
    do {
      code = Array.from({ length: 8 }, () => codeAlphabet[randomInt(codeAlphabet.length)]).join('');
    } while (rooms.has(code));
    return code;
  }

  function newMember(room, name, role) {
    const token = randomBytes(32).toString('base64url');
    const member = {
      token,
      id: randomBytes(18).toString('base64url'),
      name,
      role,
      peer: null,
      disconnectedAt: null,
      lastChatAt: 0,
    };
    room.members.set(token, member);
    return member;
  }

  function closeRoom(room, message) {
    rooms.delete(room.code);
    for (const member of connectedMembers(room)) {
      const peer = member.peer;
      member.peer = null;
      peer.room = null;
      peer.member = null;
      send(peer, { type: 'ended', message });
      peer.socket.close(1000);
    }
  }

  function attach(peer, room, member, now) {
    const previous = member.peer;
    member.peer = peer;
    member.disconnectedAt = null;
    peer.room = room;
    peer.member = member;
    if (previous !== null) {
      previous.room = null;
      previous.member = null;
      send(previous, { type: 'ended', message: 'La sesión se retomó en otra conexión.' });
      previous.socket.close(1000);
    }
    const { members, hostConnected, participants } = presence(room);
    send(peer, {
      type: 'room', code: room.code, role: member.role, resumeToken: member.token,
      participantId: member.id, state: room.state, serverTimeMs: now, members,
      hostConnected, participants, messages: room.messages,
    });
    broadcast(room, { type: 'presence', members, hostConnected, participants });
  }

  function updateState(room, input, now) {
    room.state = { ...input, revision: room.state.revision + 1, updatedAtMs: now };
    broadcast(room, { type: 'state', state: room.state, serverTimeMs: now });
  }

  function disconnect(peer, now, permanent = false) {
    const { room, member } = peer;
    if (!room || member.peer !== peer) return;
    member.peer = null;
    peer.room = null;
    peer.member = null;
    member.disconnectedAt = now;
    if (member === room.host && permanent) {
      closeRoom(room, 'El anfitrión cerró la sala.');
      return;
    }
    if (permanent) room.members.delete(member.token);
    if (member === room.host && room.state.playing) {
      const { media, positionMs, updatedAtMs } = room.state;
      const elapsed = Math.max(0, now - updatedAtMs);
      updateState(room, {
        media, positionMs: Math.min(Number.MAX_SAFE_INTEGER, positionMs + elapsed), playing: false,
      }, now);
    }
    broadcast(room, presence(room));
  }

  function expireMembers(room, now) {
    for (const member of room.members.values()) {
      if (member.disconnectedAt === null || now - member.disconnectedAt < disconnectGraceMs) {
        continue;
      }
      if (member === room.host) {
        closeRoom(room, 'La sala se cerró porque el anfitrión perdió la conexión.');
        return false;
      }
      room.members.delete(member.token);
    }
    return true;
  }

  function connect(peer, action, now) {
    if (action.type === 'create') {
      const name = cleanString(action.name, nameLimit, /\p{Cc}/u);
      const playback = cleanPlayback(action);
      if (!name || !playback) return 'invalid_request';
      if (rooms.size >= roomLimit) return 'service_full';
      const room = {
        code: newCode(), members: new Map(), host: null, messages: [], messageId: 0,
        state: { ...playback, revision: 1, updatedAtMs: now },
      };
      room.host = newMember(room, name, 'host');
      rooms.set(room.code, room);
      attach(peer, room, room.host, now);
      return null;
    }

    if (action.type !== 'join' && action.type !== 'resume') return 'invalid_request';
    const code = typeof action.code === 'string' ? action.code.trim().toUpperCase() : '';
    if (!codePattern.test(code)) return 'invalid_request';
    const room = rooms.get(code);
    if (!room || !expireMembers(room, now)) return 'room_not_found';

    if (action.type === 'resume') {
      const token = action.resumeToken;
      if (typeof token !== 'string' || !tokenPattern.test(token)) return 'invalid_session';
      const member = room.members.get(token);
      if (!member) return 'invalid_session';
      attach(peer, room, member, now);
    } else {
      const name = cleanString(action.name, nameLimit, /\p{Cc}/u);
      if (!name) return 'invalid_request';
      if (room.members.size >= memberLimit) return 'room_full';
      attach(peer, room, newMember(room, name, 'guest'), now);
    }
    return null;
  }

  function handleMessage(peer, data, binary) {
    const now = Date.now();
    peer.lastSeenAt = now;
    if (now - peer.rateStartedAt >= rateWindowMs) {
      peer.rateStartedAt = now;
      peer.rateCount = 0;
    }
    if (++peer.rateCount > rateLimit) {
      sendError(peer, 'rate_limited');
      peer.socket.close(1008);
      return;
    }
    let action;
    if (!binary) {
      try {
        action = JSON.parse(data.toString('utf8'));
      } catch {
        // Invalid frames get the same protocol error as invalid payloads.
      }
    }
    if (!action || typeof action !== 'object' || Array.isArray(action)) {
      sendError(peer, 'invalid_request');
      return;
    }
    if (action.type === 'ping' && Number.isSafeInteger(action.sentAtMs)) {
      send(peer, { type: 'pong', sentAtMs: action.sentAtMs, serverTimeMs: now });
      return;
    }
    const { room, member } = peer;
    if (room === null) {
      const failure = connect(peer, action, now);
      if (failure) {
        sendError(peer, failure);
        peer.socket.close(1008);
      }
      return;
    }

    switch (action.type) {
      case 'state': {
        if (member !== room.host) {
          sendError(peer, 'forbidden');
          return;
        }
        const playback = cleanPlayback(action);
        if (!playback) {
          sendError(peer, 'invalid_request');
          return;
        }
        updateState(room, playback, now);
        break;
      }
      case 'chat': {
        const content = cleanString(action.text, messageLimit, /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/u);
        const { replyToId } = action;
        if (!content || (replyToId !== undefined &&
            (typeof replyToId !== 'string' || !chatIdPattern.test(replyToId)))) {
          sendError(peer, 'invalid_request');
          return;
        }
        if (now - member.lastChatAt < chatIntervalMs) {
          sendError(peer, 'rate_limited');
          return;
        }
        const replyTo = replyToId === undefined ? undefined : quoteMessage(room, replyToId);
        member.lastChatAt = now;
        const message = {
          id: String(++room.messageId), name: member.name, text: content,
          sentAtMs: now, role: member.role, senderId: member.id,
          ...(replyTo ? { replyTo } : {}),
        };
        rememberMessage(room, message);
        broadcast(room, { type: 'message', message });
        break;
      }
      case 'promote':
      case 'kick': {
        if (member !== room.host) {
          sendError(peer, 'forbidden');
          return;
        }
        const participantId = cleanString(action.participantId, 128, /\p{Cc}/u);
        const target = [...room.members.values()].find((candidate) =>
          candidate !== member && candidate.id === participantId && candidate.peer !== null);
        if (!target) {
          sendError(peer, 'participant_not_found');
          return;
        }
        if (action.type === 'promote') {
          member.role = 'guest';
          target.role = 'host';
          room.host = target;
          broadcast(room, presence(room));
        } else {
          room.members.delete(target.token);
          const targetPeer = target.peer;
          target.peer = null;
          if (targetPeer) {
            targetPeer.room = null;
            targetPeer.member = null;
            send(targetPeer, {
              type: 'removed',
              message: 'El anfitrion te expulso de la sala.',
            });
            targetPeer.socket.close(4003);
          }
          broadcast(room, presence(room));
        }
        break;
      }
      case 'leave':
        disconnect(peer, now, true);
        peer.socket.close(1000);
        break;
      default:
        sendError(peer, 'invalid_request');
    }
  }

  webSockets.on('connection', (socket) => {
    const now = Date.now();
    const peer = {
      socket, room: null, member: null, openedAt: now, lastSeenAt: now, rateStartedAt: now, rateCount: 0,
    };
    peers.add(peer);
    socket.on('message', (data, binary) => handleMessage(peer, data, binary));
    socket.on('pong', () => { peer.lastSeenAt = Date.now(); });
    socket.on('error', () => socket.terminate());
    socket.on('close', () => {
      disconnect(peer, Date.now());
      peers.delete(peer);
    });
  });

  server.on('upgrade', (request, socket, head) => {
    if (request.url !== '/v1/rooms' || closing || peers.size >= socketLimit) {
      const status = request.url !== '/v1/rooms' ? '404 Not Found' : '503 Service Unavailable';
      socket.end(`HTTP/1.1 ${status}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
      return;
    }
    webSockets.handleUpgrade(request, socket, head, (connection) => {
      webSockets.emit('connection', connection);
    });
  });

  const cleanup = setInterval(() => {
    const now = Date.now();
    for (const peer of peers) {
      if (
        now - peer.lastSeenAt >= socketIdleMs ||
        (peer.room === null && now - peer.openedAt >= handshakeLimitMs)
      ) {
        peer.socket.terminate();
      }
    }
    for (const room of rooms.values()) expireMembers(room, now);
  }, cleanupIntervalMs);
  cleanup.unref();

  const ping = setInterval(() => {
    for (const { socket } of peers) {
      if (socket.readyState === WebSocket.OPEN) socket.ping();
    }
  }, 25_000);
  ping.unref();

  function close() {
    if (closing) return;
    closing = true;
    clearInterval(cleanup);
    clearInterval(ping);
    for (const { socket } of peers) socket.close(1012);
    webSockets.close();
    server.close();
  }

  return { server, close };
}
