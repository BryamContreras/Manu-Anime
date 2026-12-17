import assert from 'node:assert/strict';
import { once } from 'node:events';
import test from 'node:test';
import { WebSocket } from 'ws';
import { createRoomsServer } from './rooms.js';

const media = { animeId: 42, episode: 3, sourceId: 'example-fingerprint', language: 'Sub-Español' };
const createRoom = { type: 'create', name: 'Ana', media, positionMs: 1000, playing: true };

async function testService(t, options) {
  const service = createRoomsServer(options);
  const connections = new Set();
  t.after(async () => {
    const closed = once(service.server, 'close');
    for (const socket of connections) socket.terminate();
    service.close();
    await closed;
  });
  await new Promise((resolve) => service.server.listen(0, '127.0.0.1', resolve));
  const origin = `http://127.0.0.1:${service.server.address().port}`;

  async function connect() {
    const socket = new WebSocket(`${origin.replace('http:', 'ws:')}/v1/rooms`);
    connections.add(socket);
    const received = [];
    socket.on('message', (frame) => received.push(JSON.parse(frame)));
    await once(socket, 'open', { signal: AbortSignal.timeout(2000) });

    async function next(type, matches = () => true) {
      const signal = AbortSignal.timeout(2000);
      while (true) {
        const index = received.findIndex((event) => event.type === type && matches(event));
        if (index >= 0) return received.splice(index, 1)[0];
        await once(socket, 'message', { signal });
      }
    }

    return { socket, send: (event) => socket.send(JSON.stringify(event)), next };
  }

  return { connect, origin };
}

test('keeps playback host-only, sends a late-join snapshot, and relays chat', async (t) => {
  const service = await testService(t);
  const health = await fetch(`${service.origin}/health`);
  assert.equal(health.status, 200);
  assert.deepEqual(await health.json(), { status: 'ok' });

  const host = await service.connect();
  host.send(createRoom);
  const opened = await host.next('room');
  assert.match(opened.code, /^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{8}$/);
  assert.equal(opened.role, 'host');
  assert.equal(opened.members, 1);
  assert.equal(opened.state.revision, 1);

  const guest = await service.connect();
  guest.send({ type: 'join', code: opened.code.toLowerCase(), name: 'Bea' });
  const joined = await guest.next('room');
  assert.equal(joined.role, 'guest');
  assert.equal(joined.members, 2);
  assert.equal(joined.hostConnected, true);
  assert.notEqual(joined.resumeToken, opened.resumeToken);
  assert.deepEqual(joined.state, opened.state);
  assert.equal((await host.next('presence', (event) => event.members === 2)).hostConnected, true);

  guest.send({ type: 'state', media, positionMs: 0, playing: false });
  assert.equal((await guest.next('error')).code, 'forbidden');

  const nextEpisode = { ...media, episode: media.episode + 1 };
  host.send({ type: 'state', media: nextEpisode, positionMs: 2300, playing: false });
  const { state } = await guest.next('state');
  assert.deepEqual(state.media, nextEpisode);
  assert.equal(state.positionMs, 2300);
  assert.equal(state.playing, false);
  assert.equal(state.revision, 2);

  guest.send({ type: 'chat', text: '¡Vamos! 🍿' });
  const { message } = await host.next('message');
  assert.deepEqual(message, {
    id: '1', name: 'Bea', text: '¡Vamos! 🍿', sentAtMs: message.sentAtMs, role: 'guest',
    senderId: joined.participantId,
  });
  assert.equal(typeof message.sentAtMs, 'number');

  host.send({ type: 'chat', text: 'Listo', replyToId: message.id });
  const { message: reply } = await guest.next('message', (event) => event.message.text === 'Listo');
  assert.deepEqual(reply.replyTo, { id: message.id, name: 'Bea', text: '¡Vamos! 🍿' });

  const late = await service.connect();
  late.send({ type: 'join', code: opened.code, name: 'Cris' });
  const latest = await late.next('room');
  assert.deepEqual(latest.state, state);
  assert.deepEqual(latest.messages, [message, reply]);

  host.send({ type: 'leave' });
  assert.match((await guest.next('ended')).message, /cerró la sala/);
  assert.match((await late.next('ended')).message, /cerró la sala/);
});

test('pauses for a disconnected host, resumes a valid session, and expires rooms', async (t) => {
  const service = await testService(t, { disconnectGraceMs: 350, cleanupIntervalMs: 10 });
  const host = await service.connect();
  host.send(createRoom);
  const { code, resumeToken } = await host.next('room');
  const guest = await service.connect();
  guest.send({ type: 'join', code, name: 'Bea' });
  await guest.next('room');

  host.socket.terminate();
  const paused = await guest.next('state');
  assert.equal(paused.state.playing, false);
  assert.equal(paused.state.revision, 2);
  assert.ok(paused.state.positionMs >= createRoom.positionMs);
  assert.equal((await guest.next('presence', (event) => !event.hostConnected)).members, 1);

  const resumed = await service.connect();
  resumed.send({ type: 'resume', code, resumeToken });
  const reopened = await resumed.next('room');
  assert.equal(reopened.role, 'host');
  assert.equal(reopened.hostConnected, true);
  assert.equal(reopened.members, 2);
  assert.deepEqual(reopened.state, paused.state);

  resumed.socket.terminate();
  assert.match((await guest.next('ended')).message, /perdió la conexión/);
  const later = await service.connect();
  later.send({ type: 'join', code, name: 'Cris' });
  assert.equal((await later.next('error')).code, 'room_not_found');
});

test('limits unauthenticated commands, rejects video URLs, and validates resume tokens', async (t) => {
  const service = await testService(t);
  const first = await service.connect();
  first.send({ type: 'ping', sentAtMs: 123 });
  const pong = await first.next('pong');
  assert.equal(pong.sentAtMs, 123);
  assert.equal(typeof pong.serverTimeMs, 'number');
  first.send({ type: 'chat', text: 'Sin sala' });
  assert.equal((await first.next('error')).code, 'invalid_request');

  const invalid = await service.connect();
  invalid.send({ ...createRoom, media: { ...media, sourceId: 'https://video.example/episode.mp4' } });
  assert.equal((await invalid.next('error')).code, 'invalid_request');

  const host = await service.connect();
  host.send(createRoom);
  const { code } = await host.next('room');
  const impersonator = await service.connect();
  impersonator.send({ type: 'resume', code, resumeToken: 'a'.repeat(43) });
  assert.equal((await impersonator.next('error')).code, 'invalid_session');
  host.send({ type: 'chat', text: 'a'.repeat(401) });
  assert.equal((await host.next('error')).code, 'invalid_request');
});
