import worker, { Room } from '../src/worker.js';

export class InspectableRoom extends Room {
  async fetch(request) {
    const { pathname } = new URL(request.url);
    if (pathname === '/inspect-storage') {
      const stored = await this.ctx.storage.list();
      return Response.json({ entries: stored.size, alarm: await this.ctx.storage.getAlarm() });
    }
    if (pathname === '/simulate-lost-host' && request.method === 'POST') {
      const host = Object.values(this.room?.members ?? {}).find((member) => member.role === 'host');
      if (!host) return new Response(null, { status: 404 });
      // Model persisted membership whose transport vanished without a matching close event.
      host.peerId = crypto.randomUUID();
      await this.ctx.storage.put('room', this.room);
      return new Response(null, { status: 204 });
    }
    return super.fetch(request);
  }
}

export default {
  fetch(request, env, ctx) {
    const { pathname } = new URL(request.url);
    if (pathname.startsWith('/inspect-room/')) {
      const code = pathname.slice('/inspect-room/'.length);
      return env.ROOM.get(env.ROOM.idFromName(code)).fetch('https://test.invalid/inspect-storage');
    }
    if (pathname.startsWith('/simulate-lost-host/') && request.method === 'POST') {
      const code = pathname.slice('/simulate-lost-host/'.length);
      return env.ROOM.get(env.ROOM.idFromName(code)).fetch('https://test.invalid/simulate-lost-host', {
        method: 'POST',
      });
    }
    if (pathname === '/v1/rooms' && env.AUTH_ORIGIN) {
      return worker.fetch(new Request(new URL(pathname, env.AUTH_ORIGIN), request), env, ctx);
    }
    return worker.fetch(request, env, ctx);
  },
};
