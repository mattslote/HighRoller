// High Roller relay: one Durable Object per table code. It only passes messages between
// the host phone and the guests; all game logic stays on the host phone.
export class Room {
  constructor(state) {
    this.state = state;
    this.state.setWebSocketAutoResponse(new WebSocketRequestResponsePair('ping', 'pong'));
  }

  hostSocket() {
    return this.state.getWebSockets().find((w) => w.readyState === 1 && (w.deserializeAttachment() || {}).role === 'host');
  }

  async fetch(req) {
    if (req.headers.get('Upgrade') !== 'websocket') return new Response('Expected a websocket', { status: 426 });
    const q = new URL(req.url).searchParams;
    const role = q.get('role') === 'host' ? 'host' : 'guest';
    const name = (q.get('name') || 'Player').slice(0, 14);
    const tok = (q.get('tok') || '').slice(0, 40);
    if (!tok) return new Response('Missing token', { status: 400 });
    const host = this.hostSocket();
    let id = 0;

    if (role === 'host') {
      if (host) {
        const h = host.deserializeAttachment() || {};
        if (q.get('fresh') === '1' && h.tok !== tok) return new Response('Code in use', { status: 409 });
        try { host.close(4000, 'replaced'); } catch (e) {}
      }
    } else {
      if (!host) return new Response('No such table', { status: 404 });
      const ids = (await this.state.storage.get('ids')) || { next: 1, by: {} };
      id = ids.by[tok];
      if (!id) {
        if (this.state.getWebSockets().length >= 17) return new Response('Table is full', { status: 403 });
        id = ids.next++;
        ids.by[tok] = id;
        await this.state.storage.put('ids', ids);
      }
      for (const w of this.state.getWebSockets()) {
        const a = w.deserializeAttachment() || {};
        if (a.role === 'guest' && a.id === id) { try { w.close(4001, 'replaced'); } catch (e) {} }
      }
    }

    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    this.state.acceptWebSocket(server);
    server.serializeAttachment({ role, id, name, tok });
    server.send(JSON.stringify({ k: 'hello', id }));
    if (role === 'host') this.notifyGuests(true);
    this.pushPlayers();
    return new Response(null, { status: 101, webSocket: client });
  }

  players() {
    const list = [];
    for (const w of this.state.getWebSockets()) {
      const a = w.deserializeAttachment() || {};
      if (a.role === 'guest' && w.readyState === 1) list.push({ id: a.id, name: a.name });
    }
    return list.sort((x, y) => x.id - y.id);
  }

  pushPlayers() {
    const host = this.hostSocket();
    if (host) { try { host.send(JSON.stringify({ k: 'players', list: this.players(), host: (host.deserializeAttachment() || {}).name })); } catch (e) {} }
  }

  notifyGuests(up) {
    for (const w of this.state.getWebSockets()) {
      if ((w.deserializeAttachment() || {}).role === 'guest') { try { w.send(JSON.stringify({ k: 'host', up })); } catch (e) {} }
    }
  }

  async webSocketMessage(ws, raw) {
    if (typeof raw !== 'string' || raw.length > 200000) return;
    let m; try { m = JSON.parse(raw); } catch (e) { return; }
    const a = ws.deserializeAttachment() || {};
    if (a.role === 'guest') {
      const host = this.hostSocket();
      if (host) { try { host.send(JSON.stringify({ k: 'm', from: a.id, d: m.d })); } catch (e) {} }
    } else if (a.role === 'host') {
      for (const w of this.state.getWebSockets()) {
        const b = w.deserializeAttachment() || {};
        if (b.role === 'guest' && b.id === m.to) { try { w.send(JSON.stringify({ k: 'm', d: m.d })); } catch (e) {} }
      }
    }
  }

  async webSocketClose(ws) { this.gone(ws); }
  async webSocketError(ws) { this.gone(ws); }

  gone(ws) {
    const a = ws.deserializeAttachment() || {};
    try { ws.close(); } catch (e) {}
    if (a.role === 'host') { if (!this.hostSocket() || this.hostSocket() === ws) this.notifyGuests(false); }
    else this.pushPlayers();
  }
}

export default {
  async fetch(req, env) {
    const url = new URL(req.url);
    // works at the site root (workers.dev) and under /highroller (mattslote.com/highroller/...)
    const path = url.pathname.replace(/^\/highroller(?=\/|$)/i, '') || '/';
    const m = path.match(/^\/ws\/([A-Za-z0-9]{3,8})$/);
    if (m) {
      const stub = env.ROOM.get(env.ROOM.idFromName(m[1].toUpperCase()));
      return stub.fetch(req);
    }
    if (!env.ASSETS) return new Response('High Roller relay', { status: 200 });
    // /highroller/ABCD and similar invite links open the game page
    const page = /^\/([A-Za-z0-9]{3,8})\/?$/.test(path) && !path.includes('.') ? '/' : path;
    const res = await env.ASSETS.fetch(new Request(new URL(page, url.origin), req));
    const inv = path.match(/^\/([A-Za-z0-9]{3,8})\/?$/);
    if (!inv || path.includes('.') || !(res.headers.get('content-type') || '').includes('text/html')) return res;
    // invite links get a rich preview card in Messages, WhatsApp, Slack, etc.
    const code = inv[1].toUpperCase();
    const title = 'Join my High Roller table (' + code + ')';
    const desc = 'Poker, blackjack and roulette night. Tap to join the table. No app needed.';
    const img = url.origin.replace(/^http:/, 'https:') + (url.pathname.toLowerCase().startsWith('/highroller') ? '/highroller' : '') + '/og.png';
    const link = url.origin.replace(/^http:/, 'https:') + url.pathname;
    const tags = '<meta property="og:type" content="website"><meta property="og:site_name" content="High Roller">'
      + '<meta property="og:title" content="' + title + '"><meta property="og:description" content="' + desc + '">'
      + '<meta property="og:image" content="' + img + '"><meta property="og:image:width" content="1200"><meta property="og:image:height" content="630">'
      + '<meta property="og:url" content="' + link + '"><meta name="twitter:card" content="summary_large_image">'
      + '<meta name="twitter:title" content="' + title + '"><meta name="twitter:description" content="' + desc + '"><meta name="twitter:image" content="' + img + '">';
    return new HTMLRewriter()
      .on('title', { element(e) { e.setInnerContent('High Roller – table ' + code); } })
      .on('head', { element(e) { e.append(tags, { html: true }); } })
      .transform(res);
  },
};
