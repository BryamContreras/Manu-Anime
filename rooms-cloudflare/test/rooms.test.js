import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { once } from 'node:events';
import { setTimeout as delay } from 'node:timers/promises';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { convertV4MiniflareOptions, Miniflare } from 'miniflare';
import { WebSocket } from 'ws';
import { applyAccountMigration } from './account-migrations.js';
import { bundleWorker } from './workerd-bundle.js';

const testTimeout = 6000;
const disconnectGraceMs = 1200;
const episode = {
  animeId: 42,
  episode: 3,
  sourceId: 'provider-fingerprint',
  language: 'Sub-Español',
};
const initialPlayback = { media: episode, positionMs: 1000, playing: true };
const createCommand = { type: 'create', name: 'Ana', ...initialPlayback };
const premiumToken = 'a'.repeat(43);
const standardToken = 'c'.repeat(43);
const premiumId = '00000000-0000-4000-8000-000000000001';
const standardId = '00000000-0000-4000-8000-000000000002';
const authOrigin = 'https://login.example.test';
const premium = { headers: { Authorization: `Bearer ${premiumToken}` } };
const standard = { headers: { Authorization: `Bearer ${standardToken}` } };
const invitationPath = '/v1/social/room-invitations';

async function roomsService(t, { watchdogMs } = {}) {
  const project = new URL('../', import.meta.url);
  const runtime = new Miniflare(convertV4MiniflareOptions({
    modules: true,
    script: await bundleWorker(fileURLToPath(new URL('test/worker-fixture.js', project))),
    compatibilityDate: '2026-12-01',
    durableObjects: { ROOM: { className: 'InspectableRoom', useSQLite: true } },
    bindings: {
      ROOM_DISCONNECT_GRACE_MS: disconnectGraceMs.toString(),
      ...(watchdogMs === undefined ? {} : { ROOM_WATCHDOG_MS: watchdogMs.toString() }),
      AUTH_ORIGIN: authOrigin,
    },
    d1Databases: ['ACCOUNT_DB'],
  }));
  const clients = new Set();
  t.after(async () => {
    for (const client of clients) client.terminate();
    await runtime.dispose();
  });
  const origin = await runtime.ready;
  const wsUrl = new URL('/v1/rooms', origin);
  wsUrl.protocol = 'ws:';
  const db = await runtime.getD1Database('ACCOUNT_DB');
  await applyAccountMigration(db, '0001_accounts.sql');
  await applyAccountMigration(db, '0002_account_tier.sql');
  await db.batch([
    db.prepare('INSERT INTO accounts (id, google_subject, display_name, google_avatar, tier) VALUES (?, ?, ?, ?, ?)')
      .bind(premiumId, 'google-sub', 'Ana verificada', 'https://lh3.googleusercontent.com/test', 'premium'),
    db.prepare('INSERT INTO accounts (id, google_subject, display_name) VALUES (?, ?, ?)')
      .bind(standardId, 'google-standard', 'Cuenta estándar'),
    ...[[premiumToken, premiumId], [standardToken, standardId]].map(([token, id]) =>
      db.prepare('INSERT INTO account_sessions (token_hash, account_id, expires_at) VALUES (?, ?, ?)')
        .bind(createHash('sha256').update(token).digest('base64url'), id, Date.now() + 60_000)),
  ]);

  async function connect(action, code, options = {}) {
    const headers = { 'X-Manu-Room-Action': action, ...options.headers };
    if (code !== undefined) headers['X-Manu-Room-Code'] = code;
    const socket = new WebSocket(wsUrl, { headers, handshakeTimeout: testTimeout });
    clients.add(socket);
    const received = [];
    socket.on('message', (frame) => received.push(JSON.parse(frame)));
    socket.on('error', () => {});
    socket.once('close', () => clients.delete(socket));
    await once(socket, 'open', { signal: AbortSignal.timeout(testTimeout) });

    async function next(type, matches = () => true) {
      const signal = AbortSignal.timeout(testTimeout);
      while (true) {
        const index = received.findIndex((event) => event.type === type && matches(event));
        if (index !== -1) return received.splice(index, 1)[0];
        await once(socket, 'message', { signal });
      }
    }

    return { socket, send: (event) => socket.send(JSON.stringify(event)), next };
  }

  async function create(command = createCommand) {
    const client = await connect('create', undefined, premium);
    client.send(command);
    return { client, opened: await client.next('room') };
  }

  async function join(code, name, options = standard) {
    const client = await connect('join', code, options);
    client.send({ type: 'join', code, name });
    return { client, joined: await client.next('room') };
  }

  async function inspect(code) {
    const response = await fetch(new URL(`/inspect-room/${code}`, origin));
    assert.equal(response.status, 200);
    return response.json();
  }

  function social(path, credentials, method = 'GET', value) {
    return runtime.dispatchFetch(new URL(path, authOrigin), {
      method,
      headers: { ...credentials?.headers, ...(value ? { 'Content-Type': 'application/json' } : {}) },
      body: value ? JSON.stringify(value) : undefined,
    });
  }

  return { origin, connect, create, join, inspect, social, db };
}

async function setupFriends({ social, db }) {
  await applyAccountMigration(db, '0003_social.sql');
  await applyAccountMigration(db, '0004_room_invitations.sql');
  await applyAccountMigration(db, '0005_room_presence.sql');
  assert.equal((await social('/v1/social/requests', premium, 'POST', { accountId: standardId })).status, 200);
  assert.equal((await social(`/v1/social/requests/${premiumId}`, standard, 'PATCH', { action: 'accept' })).status, 200);
}

test('friend joins require live membership, friendship and public visibility or invitation', async (t) => {
  const service = await roomsService(t);
  await setupFriends(service);
  const { client: host, opened: room } = await service.create();
  assert.equal(room.isPublic, false);
  await host.next('presence', ({ members }) => members === 1);
  const presence = (credentials, status, roomCode) => service.social(
    '/v1/social/presence', credentials, 'POST', { status, roomCode },
  );
  const follow = (credentials = standard, friendId = premiumId) => service.connect('join_friend', undefined, {
    headers: { ...credentials.headers, 'X-Manu-Room-Friend': friendId },
  });
  const change = async (isPublic) => {
    host.send({ type: 'visibility', isPublic });
    assert.deepEqual(await host.next('visibility'), { type: 'visibility', isPublic });
  };
  const followHost = { type: 'join_friend', friendId: premiumId };

  assert.equal((await presence(premium, 'in_room', room.code)).status, 200);
  await assert.rejects(follow(), /Unexpected server response: 403/);
  const { client: codeGuest } = await service.join(room.code, null, standard);
  codeGuest.send({ type: 'visibility', isPublic: true });
  assert.equal((await codeGuest.next('error')).operation, 'visibility');
  assert.equal((await presence(standard, 'in_room', room.code)).status, 200);
  codeGuest.send({ type: 'leave' });
  await host.next('presence', ({ members }) => members === 1);

  await change(true);
  await change(true);
  await assert.rejects(follow(premium, standardId), /Unexpected server response: 404/);
  const publicGuest = await follow();
  publicGuest.send(followHost);
  assert.equal((await publicGuest.next('room')).isPublic, true);
  publicGuest.send({ type: 'leave' });
  await host.next('presence', ({ members }) => members === 1);

  const opening = await follow();
  await change(false);
  opening.send(followHost);
  assert.equal((await opening.next('error')).code, 'room_private');

  assert.equal((await service.social(invitationPath, premium, 'POST', {
    accountId: standardId, roomCode: room.code,
  })).status, 200);
  assert.equal((await presence(premium, 'online')).status, 200);
  const invited = await follow();
  invited.send(followHost);
  assert.equal((await invited.next('room')).isPublic, false);
  invited.send({ type: 'leave' });
  await host.next('presence', ({ members }) => members === 1);

  await service.db.prepare('UPDATE room_invitations SET expires_at = 1').run();
  assert.equal((await presence(premium, 'in_room', room.code)).status, 200);
  await assert.rejects(follow(), /Unexpected server response: 403/);
  await change(true);
  assert.equal((await service.social(`/v1/social/friends/${premiumId}`, standard, 'DELETE')).status, 200);
  await assert.rejects(follow(), /Unexpected server response: 403/);
});

test('room invitations are private, require accepted friendship and membership, and expire', async (t) => {
  const service = await roomsService(t);
  const { opened: room } = await service.create();
  await applyAccountMigration(service.db, '0003_social.sql');
  await applyAccountMigration(service.db, '0004_room_invitations.sql');
  const { social, db } = service;

  assert.equal((await social(invitationPath)).status, 401);
  const invite = () => social(invitationPath, premium, 'POST', { accountId: standardId, roomCode: room.code });
  assert.equal((await invite()).status, 403);
  await social('/v1/social/requests', premium, 'POST', { accountId: standardId });
  assert.equal((await invite()).status, 403);
  await social(`/v1/social/requests/${premiumId}`, standard, 'PATCH', { action: 'accept' });
  assert.equal((await social(invitationPath, standard, 'POST', { accountId: premiumId, roomCode: room.code })).status, 403);
  assert.equal((await social('/authorize-invitation', premium, 'POST', { senderId: premiumId, code: room.code })).status, 404);

  assert.equal((await invite()).status, 200);
  assert.equal((await invite()).status, 200);
  const mailbox = async () => (await (await social(invitationPath, standard)).json()).invitations;
  const received = await mailbox();
  assert.equal(received.length, 1);
  assert.equal(received[0].roomCode, room.code);
  assert.equal(received[0].inviter.id, premiumId);
  assert.equal(received[0].inviter.tier, 'premium');
  assert.ok(received[0].expiresAtMs > Date.now());
  assert.deepEqual(await (await social(invitationPath, premium)).json(), { invitations: [] });
  const firstPath = `${invitationPath}/${received[0].id}`;
  assert.equal((await social(firstPath, premium, 'DELETE')).status, 200);
  assert.deepEqual(await mailbox(), received);

  await db.prepare('UPDATE room_invitations SET expires_at = 1').run();
  assert.deepEqual(await mailbox(), []);
  assert.equal((await invite()).status, 200);
  const fresh = await mailbox();
  assert.equal(fresh.length, 1);
  assert.notEqual(fresh[0].id, received[0].id);
  assert.equal((await service.join(fresh[0].roomCode, null, standard)).joined.role, 'guest');
  assert.equal((await social(`${invitationPath}/${fresh[0].id}`, standard, 'DELETE')).status, 200);
  assert.deepEqual(await mailbox(), []);
});

test('only a host may ban a verified account, which cannot rejoin the same room', async (t) => {
  const service = await roomsService(t);
  await setupFriends(service);
  const { client: host, opened: room } = await service.create();
  const first = await service.join(room.code, null, standard);
  first.client.send({ type: 'ban', participantId: room.participantId });
  assert.equal((await first.client.next('error')).code, 'forbidden');
  const observer = await service.join(room.code, null, premium);

  host.send({ type: 'kick', participantId: first.joined.participantId });
  assert.match((await first.client.next('removed')).message, /expulsó/);
  const second = await service.join(room.code, null, standard);
  const duplicate = await service.join(room.code, null, standard);
  host.send({ type: 'ban', participantId: second.joined.participantId });
  const removed = await Promise.all([second.client.next('removed'), duplicate.client.next('removed')]);
  assert.ok(removed.every((event) => event.message.includes('bloqueó')));

  const attemptedJoin = await service.connect('join', room.code, standard);
  attemptedJoin.send({ type: 'join', code: room.code });
  assert.equal((await attemptedJoin.next('error')).code, 'room_banned');
  const attemptedResume = await service.connect('resume', room.code, standard);
  attemptedResume.send({ type: 'resume', code: room.code, resumeToken: second.joined.resumeToken });
  assert.equal((await attemptedResume.next('error')).code, 'room_banned');
  const invitation = await service.social(invitationPath, premium, 'POST', { accountId: standardId, roomCode: room.code });
  assert.equal(invitation.status, 403);
  assert.match((await invitation.json()).message, /baneada/);

  const { opened: another } = await service.create();
  assert.equal((await service.join(another.code, null, standard)).joined.role, 'guest');
  host.send({ type: 'leave' });
  await observer.client.next('ended');
  assert.deepEqual(await service.inspect(room.code), { entries: 0, alarm: null });
});

test('routes private codes and relays host playback and chat on Cloudflare workerd', async (t) => {
  const service = await roomsService(t);
  const health = await fetch(new URL('/health', service.origin));
  assert.equal(health.status, 200);

  const { client: host, opened } = await service.create();
  assert.match(opened.code, /^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{8}$/);
  assert.equal(opened.role, 'host');
  assert.equal(opened.members, 1);
  assert.deepEqual(opened.state.media, episode);

  const { client: separateHost, opened: separate } = await service.create({
    ...createCommand,
    name: 'Dani',
    media: { ...episode, animeId: 89 },
  });
  assert.notEqual(separate.code, opened.code);

  const { client: guest, joined } = await service.join(opened.code, 'Bea');
  assert.equal(joined.role, 'guest');
  assert.equal(joined.members, 2);
  assert.notEqual(joined.resumeToken, opened.resumeToken);
  assert.deepEqual(joined.state, opened.state);
  assert.equal((await host.next('presence', (event) => event.members === 2)).hostConnected, true);

  guest.send({ type: 'state', ...initialPlayback, positionMs: 0 });
  assert.equal((await guest.next('error')).code, 'forbidden');

  const nextEpisode = { ...episode, episode: episode.episode + 1 };
  host.send({ type: 'state', media: nextEpisode, positionMs: 2300, playing: false });
  const { state } = await guest.next('state');
  assert.deepEqual(state.media, nextEpisode);
  assert.equal(state.positionMs, 2300);
  assert.equal(state.playing, false);
  assert.equal(state.revision, 2);

  guest.send({ type: 'chat', text: '¡Vamos! 🍿' });
  const { message } = await host.next('message', ({ message }) => !message.kind);
  assert.equal(message.name, 'Cuenta estándar');
  assert.equal(message.role, 'guest');
  assert.equal(message.text, '¡Vamos! 🍿');

  const { client: late, joined: snapshot } = await service.join(opened.code, 'Cris');
  assert.deepEqual(snapshot.state, state);
  assert.deepEqual(snapshot.messages.filter((entry) => !entry.kind), [message]);

  const { joined: isolated } = await service.join(separate.code, 'Eva');
  assert.equal(isolated.state.media.animeId, 89);
  assert.equal(isolated.state.revision, 1);
  assert.ok(isolated.messages.every((entry) => entry.kind === 'join'));
  assert.ok((await service.inspect(opened.code)).entries > 0);

  host.send({ type: 'leave' });
  await Promise.all([guest.next('ended'), late.next('ended')]);
  assert.deepEqual(await service.inspect(opened.code), { entries: 0, alarm: null });
  await assert.rejects(service.connect('join', opened.code, standard), /404/);
  separateHost.send({ type: 'leave' });
});

test('snapshots replies from the current chat without nesting or trusting sender input', async (t) => {
  const service = await roomsService(t);
  const { client: host, opened } = await service.create();
  const { client: guest } = await service.join(opened.code, 'Bea');
  guest.send({ type: 'chat', text: '🍿'.repeat(180) });
  const { message: original } = await host.next('message', ({ message }) => !message.kind);
  assert.equal(original.replyTo, undefined);

  host.send({ type: 'chat', text: 'Vale', replyToId: { id: original.id } });
  assert.equal((await host.next('error')).code, 'invalid_request');
  host.send({
    type: 'chat', text: 'Vale', replyToId: original.id,
    replyTo: { id: '42', name: 'Otro nombre', text: 'Otro texto' },
  });
  const { message: reply } = await guest.next('message', (event) => event.message.text === 'Vale');
  assert.deepEqual(reply.replyTo, {
    id: original.id, name: 'Cuenta estándar', text: `${'🍿'.repeat(159)}…`,
  });

  const { client: late, joined } = await service.join(opened.code, 'Cris');
  assert.deepEqual(joined.messages.filter((entry) => !entry.kind), [original, reply]);
  late.send({ type: 'chat', text: 'Otra respuesta', replyToId: reply.id });
  assert.deepEqual((await host.next('message', (event) => event.message.text === 'Otra respuesta')).message.replyTo,
    { id: reply.id, name: reply.name, text: 'Vale' });

  const { client: separateHost } = await service.create();
  separateHost.send({ type: 'chat', text: 'En otra sala', replyToId: original.id });
  assert.equal((await separateHost.next('message', ({ message }) => !message.kind)).message.replyTo, undefined);
});

test('retains quote previews after messages leave the join history', async (t) => {
  const service = await roomsService(t);
  const { client: host, opened } = await service.create();
  const { client: author } = await service.join(opened.code, 'Bea');
  author.send({ type: 'chat', text: 'El primer mensaje' });
  const { message: original } = await host.next('message', ({ message }) => !message.kind);

  const chatters = await Promise.all(Array.from({ length: 8 }, (_, index) =>
    service.join(opened.code, `Participante ${index}`)));
  for (let round = 0; round < 4; round++) {
    for (const { client } of chatters) client.send({ type: 'chat', text: `Ronda ${round}` });
    for (let index = 0; index < chatters.length; index++) {
      await host.next('message', ({ message }) => !message.kind);
    }
    if (round < 3) await delay(475);
  }

  const { client: late, joined } = await service.join(opened.code, 'Cris');
  assert.equal(joined.messages.length, 32);
  assert.equal(joined.messages.some(({ id }) => id === original.id), false);
  host.send({ type: 'chat', text: 'Retomo tu mensaje', replyToId: original.id });
  const { message: reply } = await late.next('message');
  assert.deepEqual(reply.replyTo, { id: original.id, name: 'Cuenta estándar', text: original.text });
});

test('restores a host during the grace period and erases an empty expired room by alarm', async (t) => {
  const service = await roomsService(t);
  const { client: host, opened } = await service.create();
  const { client: guest } = await service.join(opened.code, 'Bea');
  host.socket.terminate();

  const paused = (await guest.next('state')).state;
  assert.equal(paused.playing, false);
  assert.equal(paused.revision, 2);
  assert.ok(paused.positionMs >= initialPlayback.positionMs);
  assert.equal((await guest.next('presence', (event) => !event.hostConnected)).members, 1);

  const resumed = await service.connect('resume', opened.code, premium);
  resumed.send({ type: 'resume', code: opened.code, resumeToken: opened.resumeToken });
  const recovery = await resumed.next('room');
  assert.equal(recovery.role, 'host');
  assert.equal(recovery.hostConnected, true);
  assert.equal(recovery.members, 2);
  assert.deepEqual(recovery.state, paused);

  resumed.socket.terminate();
  await guest.next('presence', (event) => !event.hostConnected);
  const guestClosed = once(guest.socket, 'close', { signal: AbortSignal.timeout(testTimeout) });
  guest.send({ type: 'leave' });
  await guestClosed;
  const waiting = await service.inspect(opened.code);
  assert.ok(waiting.entries > 0);
  assert.equal(typeof waiting.alarm, 'number');

  const timeoutAt = Date.now() + testTimeout;
  let stored;
  do {
    await delay(50);
    stored = await service.inspect(opened.code);
  } while ((stored.entries !== 0 || stored.alarm !== null) && Date.now() < timeoutAt);
  assert.deepEqual(stored, { entries: 0, alarm: null });
  await assert.rejects(service.connect('resume', opened.code, premium), /404/);
});

test('watchdog recovers a missing host transport without expiring a healthy room', async (t) => {
  const service = await roomsService(t, { watchdogMs: 350 });
  const { client: healthyHost, opened: healthy } = await service.create();
  const { client: host, opened } = await service.create();
  const { client: guest } = await service.join(opened.code, 'Bea');
  assert.equal(typeof (await service.inspect(opened.code)).alarm, 'number');

  const missing = await fetch(new URL(`/simulate-lost-host/${opened.code}`, service.origin), { method: 'POST' });
  assert.equal(missing.status, 204);
  host.socket.terminate();

  const paused = (await guest.next('state')).state;
  assert.equal(paused.playing, false);
  assert.equal(paused.revision, 2);
  assert.equal((await guest.next('presence', (event) => !event.hostConnected)).members, 1);
  assert.equal((await service.inspect(opened.code)).entries, 1);

  const resumed = await service.connect('resume', opened.code, premium);
  resumed.send({ type: 'resume', code: opened.code, resumeToken: opened.resumeToken });
  const recovery = await resumed.next('room');
  assert.equal(recovery.role, 'host');
  assert.equal(recovery.members, 2);
  assert.deepEqual(recovery.state, paused);

  const missingAgain = await fetch(new URL(`/simulate-lost-host/${opened.code}`, service.origin), { method: 'POST' });
  assert.equal(missingAgain.status, 204);
  resumed.socket.terminate();
  await guest.next('presence', (event) => !event.hostConnected);
  await guest.next('ended');
  assert.deepEqual(await service.inspect(opened.code), { entries: 0, alarm: null });
  await assert.rejects(service.connect('join', opened.code, standard), /404/);

  const { joined } = await service.join(healthy.code, 'Cris');
  assert.equal(joined.hostConnected, true);
  assert.equal(joined.state.playing, true);
  assert.equal(joined.state.revision, 1);
  healthyHost.send({ type: 'leave' });
});

test('validates routing and guards room identity on Cloudflare workerd', async (t) => {
  const service = await roomsService(t);
  await assert.rejects(service.connect('join', 'invalid'), /400/);
  await assert.rejects(service.connect('join', 'ZZZZZZZZ', standard), /404/);
  assert.deepEqual(await service.inspect('ZZZZZZZZ'), { entries: 0, alarm: null });

  const invalid = await service.connect('create', undefined, premium);
  invalid.send({ ...createCommand, media: { ...episode, sourceId: 'https://video.example/video.mp4' } });
  assert.equal((await invalid.next('error')).code, 'invalid_request');

  const { client: host, opened } = await service.create();
  const impersonator = await service.connect('resume', opened.code, standard);
  impersonator.send({ type: 'resume', code: opened.code, resumeToken: opened.resumeToken });
  assert.equal((await impersonator.next('error')).code, 'invalid_session');

  const wrongRoom = await service.connect('join', opened.code, standard);
  const otherCode = opened.code === 'AAAAAAAA' ? 'ZZZZZZZZ' : 'AAAAAAAA';
  wrongRoom.send({ type: 'join', code: otherCode, name: 'Bea' });
  assert.equal((await wrongRoom.next('error')).code, 'invalid_request');

  host.send({ type: 'ping', sentAtMs: 123 });
  const pong = await host.next('pong');
  assert.equal(pong.sentAtMs, 123);
  assert.equal(typeof pong.serverTimeMs, 'number');
  host.send({ type: 'leave' });
});

test('uses the account profile in rooms and protects authenticated reconnects', async (t) => {
  const service = await roomsService(t);
  const spoof = encodeURIComponent(JSON.stringify({
    id: 'spoof-id', name: 'Perfil falso', avatarUrl: null,
  }));
  await assert.rejects(service.connect('create'), /403/);
  await assert.rejects(
    service.connect('create', undefined, { headers: { Authorization: `Bearer ${standardToken}` } }),
    /403/,
  );
  await assert.rejects(
    service.connect('create', undefined, { headers: { Authorization: 'Bearer ' + 'b'.repeat(43) } }),
    /401/,
  );

  const auth = { headers: { ...premium.headers, 'X-Manu-Room-Profile': spoof } };
  const host = await service.connect('create', undefined, auth);
  host.send(createCommand);
  const opened = await host.next('room');
  const avatar = 'https://lh3.googleusercontent.com/test';
  const country = opened.participants[0].country;
  assert.ok(country === null || /^[A-Z]{2}$/.test(country));
  const hostParticipant = {
    id: opened.participants[0].id, role: 'host', name: 'Ana verificada', avatarUrl: avatar,
    country, authenticated: true, tier: 'premium',
  };
  assert.deepEqual(opened.participants, [hostParticipant]);
  assert.notEqual(hostParticipant.id, opened.resumeToken);

  await assert.rejects(service.connect('join', opened.code, { headers: { 'X-Manu-Room-Profile': spoof } }), /401/);
  await assert.rejects(service.connect('join', opened.code, {
    headers: { Authorization: `Bearer ${'b'.repeat(43)}` },
  }), /401/);
  await assert.rejects(service.connect('resume', opened.code), /401/);
  const guest = await service.connect('join', opened.code, {
    headers: { ...standard.headers, 'X-Manu-Room-Profile': spoof },
  });
  guest.send({ type: 'join', code: opened.code, name: 'Bea invitada' });
  const joined = await guest.next('room');
  assert.deepEqual(joined.participants[0], hostParticipant);
  assert.equal(joined.participants[1].name, 'Cuenta estándar');
  assert.equal(joined.participants[1].authenticated, true);

  host.send({ type: 'chat', text: 'Hola' });
  const { message } = await guest.next('message', ({ message }) => !message.kind);
  assert.equal(message.name, hostParticipant.name);
  assert.equal(message.avatarUrl, avatar);
  assert.equal(message.authenticated, true);

  const resumed = await service.connect('resume', opened.code, auth);
  resumed.send({ type: 'resume', code: opened.code, resumeToken: opened.resumeToken });
  const resumedRoom = await resumed.next('room');
  assert.deepEqual(resumedRoom.participants.find(({ role }) => role === 'host'), hostParticipant);
  assert.equal(resumedRoom.role, 'host');
  await host.next('ended');
  resumed.send({ type: 'leave' });
  await guest.next('ended');
});

test('announces verified arrivals and departures once across resumed and duplicate connections', async (t) => {
  const service = await roomsService(t);
  const { client: host, opened: room } = await service.create();
  await host.next('presence', ({ members }) => members === 1);
  assert.deepEqual(room.messages.map(({ kind, name, text }) => ({ kind, name, text })), [
    { kind: 'join', name: 'Ana verificada', text: 'Se ha unido' },
  ]);
  const first = await service.join(room.code, 'Un nombre inventado');
  await host.next('presence', ({ members }) => members === 2);
  const arrived = (await host.next('message', ({ message }) => message.kind === 'join')).message;
  assert.deepEqual(first.joined.messages.at(-1), arrived);
  assert.equal(arrived.name, 'Cuenta estándar');
  assert.equal(arrived.text, 'Se ha unido');
  assert.equal(arrived.senderId, first.joined.participantId);

  first.client.socket.terminate();
  await host.next('presence', ({ members }) => members === 1);
  const resumed = await service.connect('resume', room.code, standard);
  resumed.send({ type: 'resume', code: room.code, resumeToken: first.joined.resumeToken });
  assert.deepEqual((await resumed.next('room')).messages, first.joined.messages);
  await host.next('presence', ({ members }) => members === 2);

  const duplicate = await service.join(room.code);
  assert.deepEqual(duplicate.joined.messages, first.joined.messages);
  await host.next('presence', ({ members }) => members === 3);
  resumed.send({ type: 'leave' });
  await host.next('presence', ({ members }) => members === 2);
  duplicate.client.send({
    type: 'chat', text: 'Sigo aquí', kind: 'leave', replyToId: arrived.id,
  });
  const chat = (await host.next('message')).message;
  assert.equal(chat.text, 'Sigo aquí');
  assert.equal(chat.kind, undefined);
  assert.equal(chat.replyTo, undefined);

  duplicate.client.send({ type: 'leave' });
  await host.next('presence', ({ members }) => members === 1);
  const departure = (await host.next('message')).message;
  assert.equal(departure.kind, 'leave');
  assert.equal(departure.text, 'Se ha ido');
  assert.equal(departure.name, arrived.name);
  assert.equal(departure.senderId, duplicate.joined.participantId);

  const returned = await service.join(room.code);
  await host.next('presence', ({ members }) => members === 2);
  assert.equal((await host.next('message')).message.kind, 'join');
  returned.client.socket.terminate();
  await host.next('presence', ({ members }) => members === 1);
  const expired = (await host.next('message')).message;
  assert.equal(expired.kind, 'leave');
  assert.equal(expired.senderId, returned.joined.participantId);
  assert.equal(expired.text, 'Se ha ido');
});
