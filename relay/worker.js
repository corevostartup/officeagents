// OfficeAgents — relay da Empresa Remota (Cloudflare Workers Free)
// Uma sala por empresa (Durable Object SQLite + WebSocket Hibernation).
// Host publica snapshot só quando muda; viewers assistem; presença pelo nome.
export class CompanyRoom {
  constructor(state) { this.state = state; }
  async fetch(req) {
    if (req.headers.get("Upgrade") !== "websocket") return new Response("ws only", {status:426});
    const url = new URL(req.url);
    const role = url.searchParams.get("role") || "viewer";
    const name = (url.searchParams.get("name") || "").slice(0,60);
    if (!name) return new Response("nome obrigatorio", {status:400});
    const pair = new WebSocketPair();
    this.state.acceptWebSocket(pair[1], [role]);
    pair[1].serializeAttachment({role, name});
    const snap = await this.state.storage.get("snapshot");
    if (snap && role === "viewer") pair[1].send(JSON.stringify({type:"snapshot", data:snap}));
    this.broadcastPresence();
    return new Response(null, {status:101, webSocket: pair[0]});
  }
  viewers() {
    return this.state.getWebSockets("viewer").map(ws => {
      try { return ws.deserializeAttachment()?.name; } catch { return null; }
    }).filter(Boolean);
  }
  broadcastPresence() {
    const msg = JSON.stringify({type:"presence", viewers:this.viewers()});
    for (const ws of this.state.getWebSockets()) { try { ws.send(msg); } catch {} }
  }
  async webSocketMessage(ws, message) {
    const att = ws.deserializeAttachment() || {};
    if (att.role !== "host") return; // viewer só assiste (etapa 4 depois)
    let obj; try { obj = JSON.parse(message); } catch { return; }
    if (obj.type === "snapshot") {
      await this.state.storage.put("snapshot", obj.data);
      const msg = JSON.stringify({type:"snapshot", data:obj.data});
      for (const v of this.state.getWebSockets("viewer")) { try { v.send(msg); } catch {} }
    }
  }
  async webSocketClose() { this.broadcastPresence(); }
  async webSocketError() { this.broadcastPresence(); }
}
export default {
  async fetch(req, env) {
    const url = new URL(req.url);
    const room = url.searchParams.get("room") || "";
    if (!/^[A-Za-z0-9-]{8,64}$/.test(room)) return new Response("room invalida", {status:400});
    const id = env.COMPANY_ROOM.idFromName(room);
    return env.COMPANY_ROOM.get(id).fetch(req);
  }
};
