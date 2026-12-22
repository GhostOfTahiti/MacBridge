// The address agents in the cloud knock on. It runs on the owner's own Cloudflare account and passes messages between
// them and one Mac. It keeps no files and no messages, only who may knock. The Mac still decides everything itself.
import { DurableObject } from "cloudflare:workers";
import icon from "../Resources/Brand/connector-icon.png";
import phoneIcon from "../Resources/Brand/phone-icon.png";
import phoneGate from "../Resources/Brand/phone-gate.png";
import phonePage from "./phone.html";

const day = 86_400_000, versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];
const known = { "chatgpt.com": "ChatGPT", "openai.com": "ChatGPT", "claude.ai": "Claude", "claude.com": "Claude", "grok.com": "Grok", "x.ai": "Grok", "google.com": "Gemini" };
const apps = { grokbot: "Grok Bot", grok: "Grok", claude: "Claude", chatgpt: "ChatGPT", cursor: "Cursor", vscode: "VS Code" };

export default {
  fetch(request, env) {
    const { pathname, origin } = new URL(request.url);
    // Strangers are answered here, so they never wake the rest.
    if (pathname === "/mcp" && !/^Bearer mb_/.test(request.headers.get("authorization") ?? "")) return stranger(origin);
    if (pathname.startsWith("/.well-known/")) return wellKnown(pathname, origin);
    const picture = { "/icon.png": icon, "/favicon.ico": icon, "/phone-icon.png": phoneIcon, "/phone-gate.png": phoneGate }[pathname];
    if (picture) return new Response(picture, { headers: { "content-type": "image/png", "cache-control": "public, max-age=86400" } });
    if (pathname.startsWith("/phone") && request.method === "GET") return phone(new URL(request.url));
    if (["/phone", "/mac", "/mcp", "/register", "/authorize", "/authorize/wait", "/token"].includes(pathname)) return env.GATE.getByName("gate").fetch(request);
    return pathname === "/" ? page("MacBridge", "This address belongs to one Mac. Its owner decides who comes in.") : new Response("Not here", { status: 404 });
  },
};

export class Gate extends DurableObject {
  waiting = new Map(); // question to the Mac → what to do with its answer
  joins = new Map(); // ticket → an app waiting for the owner's finger

  constructor(ctx, env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`CREATE TABLE IF NOT EXISTS notes(name TEXT PRIMARY KEY, value TEXT);
      CREATE TABLE IF NOT EXISTS apps(id TEXT PRIMARY KEY, back TEXT, made INTEGER);
      CREATE TABLE IF NOT EXISTS codes(hash TEXT PRIMARY KEY, app TEXT, back TEXT, challenge TEXT, link TEXT, until INTEGER);
      CREATE TABLE IF NOT EXISTS keys(hash TEXT PRIMARY KEY, kind TEXT, app TEXT, link TEXT, until INTEGER);`);
    if (!this.row("SELECT 1 FROM pragma_table_info('apps') WHERE name = 'name'")) this.sql.exec("ALTER TABLE apps ADD COLUMN name TEXT");
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));
  }
  row(q, ...a) { return this.sql.exec(q, ...a).toArray()[0]; }
  note(name) { const r = this.row("SELECT value FROM notes WHERE name = ?", name); return r ? JSON.parse(r.value) : undefined; }
  keep(name, value) { this.sql.exec("INSERT OR REPLACE INTO notes VALUES(?, ?)", name, JSON.stringify(value)); }

  async fetch(request) {
    const url = new URL(request.url), at = `${request.method} ${url.pathname}`;
    switch (at) {
      case "GET /mac": return this.macKnocks(request, url);
      case "POST /mcp": return this.mcp(request, url);
      case "POST /register": return this.register(request);
      case "GET /authorize": return this.authorize(url.searchParams, url);
      case "POST /authorize": return this.askOwner(request, url);
      case "POST /authorize/wait": return this.waitForOwner(request);
      case "POST /token": return this.token(request);
      case "POST /phone": return this.phone(request, url);
    }
    return new Response(null, { status: 405 });
  }

  // ---- The Mac. It calls out to here, and proves itself with a key that never leaves it.

  macKnocks(request, url) {
    if (request.headers.get("upgrade") !== "websocket") return new Response(null, { status: 426 });
    const strangers = this.ctx.getWebSockets().filter((w) => !w.deserializeAttachment()?.mac);
    strangers.filter((w) => w.deserializeAttachment().at < Date.now() - 10_000).forEach((w) => w.close(4001, "Too slow"));
    if (strangers.length > 8) return new Response(null, { status: 429 });
    const [theirs, ours] = Object.values(new WebSocketPair()), nonce = secret();
    this.ctx.acceptWebSocket(ours);
    ours.serializeAttachment({ nonce, host: url.host, at: Date.now() });
    ours.send(JSON.stringify({ t: "prove", nonce }));
    return new Response(null, { status: 101, webSocket: theirs });
  }
  mac() { return this.ctx.getWebSockets().find((w) => w.readyState === WebSocket.OPEN && w.deserializeAttachment()?.mac); }

  async webSocketMessage(ws, text) {
    const who = ws.deserializeAttachment();
    let m; try { m = JSON.parse(text); } catch { return ws.close(4002, "Not understood"); }
    if (!who?.mac) {
      if (m.t !== "mac" || !(await this.isTheMac(m.sign, `macbridge|${who.host}|${who.nonce}`))) return ws.close(4003, "Not this Mac");
      this.ctx.getWebSockets().filter((w) => w !== ws && w.deserializeAttachment()?.mac).forEach((w) => { w.serializeAttachment({}); w.close(4000, "Replaced"); });
      ws.serializeAttachment({ mac: true });
      return ws.send(JSON.stringify({ t: "welcome", phones: true }));
    }
    if (m.t === "answer") this.waiting.get(m.id)?.(m);
    if (m.t === "menu") this.keep("menu", { version: m.version, guide: m.guide, tools: m.tools });
    if (m.t === "open") this.keep("open", m.until); // new apps may ask to connect until then
    if (m.t === "phones") this.keep("phones", { known: m.known, until: m.until }); // the owner's phones, and until when a new one may ask
    if (m.t === "links") // the Mac's own list is the one that counts
      for (const { link } of this.sql.exec("SELECT DISTINCT link FROM keys").toArray()) if (!m.links.includes(link)) this.sql.exec("DELETE FROM keys WHERE link = ?", link);
  }
  async isTheMac(sign, words) {
    try {
      const key = await crypto.subtle.importKey("raw", bytes(this.env.MAC_KEY), { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
      return await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, key, bytes(sign), new TextEncoder().encode(words));
    } catch { return false; }
  }
  webSocketClose(ws) { if (ws.deserializeAttachment()?.mac) [...this.waiting.values()].forEach((done) => done({ lost: true })); }
  webSocketError(ws) { this.webSocketClose(ws); }

  /** Asks the Mac something and waits. `gone` when it can't be reached, `late` when it takes too long. */
  askMac(message, seconds) {
    const mac = this.mac();
    if (!mac) return Promise.resolve({ gone: true });
    return new Promise((done) => {
      const id = crypto.randomUUID(), finish = (a) => { clearTimeout(clock); this.waiting.delete(id); done(a); };
      const clock = setTimeout(() => finish({ late: true }), seconds * 1000);
      this.waiting.set(id, finish);
      mac.send(JSON.stringify({ ...message, id }));
    });
  }

  // ---- The owner's phone. It sees requests and answers them. The Mac checks every yes itself, so nothing here can say one.

  async phone(request, url) {
    if (request.headers.get("origin") !== url.origin) return json({ out: true }, 403);
    let m; try { m = JSON.parse(await small(request, 20_000)); } catch { return json({ out: true }, 400); }
    const { known = [], until = 0 } = this.note("phones") ?? {};
    if (typeof m?.code === "string" ? until < Date.now() : typeof m?.key !== "string" || !known.includes(await hash(m.key))) return json({ out: true }, 401);
    const a = await this.askMac({ t: "phone", say: m }, m.do === "join" ? 130 : 15);
    return json(a.result ?? { gone: true });
  }

  // ---- Agents that are in, speaking MCP.

  async mcp(request, url) {
    const key = request.headers.get("authorization").slice(7), me = this.row("SELECT link FROM keys WHERE hash = ? AND kind = 'use' AND until > ?", await hash(key), Date.now());
    if (!me) return stranger(url.origin);
    let m; try { m = JSON.parse(await small(request, 16_000_000)); } catch { return json({ jsonrpc: "2.0", id: null, error: { code: -32700, message: "That isn't a message MacBridge can read." } }, 400); }
    const all = await Promise.all((Array.isArray(m) ? m : [m]).slice(0, 20).map((one) => this.one(one, me.link, url.origin))), answers = all.filter(Boolean);
    return answers.length ? json(Array.isArray(m) ? answers : answers[0]) : new Response(null, { status: 202 });
  }
  async one(m, link, origin) {
    if (m?.id === undefined || typeof m.method !== "string") return null;
    const reply = (result) => ({ jsonrpc: "2.0", id: m.id, result }), menu = this.note("menu") ?? {};
    switch (m.method) {
      case "initialize": return reply({ protocolVersion: versions.includes(m.params?.protocolVersion) ? m.params.protocolVersion : versions[0], capabilities: { tools: {} }, serverInfo: { name: "MacBridge", title: "MacBridge", version: menu.version ?? "0", icons: [{ src: `${origin}/icon.png`, mimeType: "image/png", sizes: ["224x224"] }] }, instructions: menu.guide ?? "" });
      case "ping": return reply({});
      case "tools/list": return reply({ tools: menu.tools ?? [] });
      case "tools/call": {
        const a = await this.askMac({ t: "call", link, tool: m.params?.name ?? "", args: m.params?.arguments ?? {} }, 55);
        const sorry = a.gone ? "The Mac can't be reached. It's asleep, off or offline. Try again later." : a.lost ? "The Mac went offline before this finished. Check what was done before you try again." : a.late ? "The Mac didn't answer in time. Check what was done before you try again." : null;
        return reply(sorry ? { content: [{ type: "text", text: sorry }], isError: true } : a.result);
      }
    }
    return { jsonrpc: "2.0", id: m.id, error: { code: -32601, message: "MacBridge doesn't know that request." } };
  }

  // ---- Apps that want in (OAuth 2.1). Only while the owner has pressed "Connect an agent" on the Mac.

  isOpen() { return (this.note("open") ?? 0) > Date.now(); }

  async register(request) {
    if (!this.isOpen()) return json({ error: "access_denied", error_description: "On the Mac, open MacBridge, Setup, and press Connect an agent. Then try again." }, 403);
    let b; try { b = JSON.parse(await small(request, 20_000)); } catch { b = {}; }
    const back = [b.redirect_uris].flat();
    if (!back.length || back.length > 5 || !back.every((u) => isWeb(u) || isHere(u) || schemeOf(u))) return json({ error: "invalid_redirect_uri" }, 400);
    const id = crypto.randomUUID(), name = String(b.client_name ?? "").replace(/[^\p{L}\p{N} ._-]/gu, "").trim().slice(0, 17);
    this.sql.exec("INSERT INTO apps(id, back, made, name) VALUES(?, ?, ?, ?)", id, JSON.stringify(back), Date.now(), name);
    if (!(await this.ctx.storage.getAlarm())) await this.ctx.storage.setAlarm(Date.now() + day);
    return json({ client_id: id, client_id_issued_at: Math.floor(Date.now() / 1000), client_name: name, redirect_uris: back, token_endpoint_auth_method: "none", grant_types: ["authorization_code", "refresh_token"], response_types: ["code"] }, 201);
  }
  /** The app's request, if everything in it is right. */
  check(q, url) {
    const app = this.row("SELECT * FROM apps WHERE id = ?", q.get("client_id") ?? ""), back = q.get("redirect_uri") ?? "";
    if (!app || !JSON.parse(app.back).some((u) => u === back || (isHere(u) && isHere(back) && portless(u) === portless(back)))) return null; // an app may pick a new port each time
    if (q.get("response_type") !== "code" || q.get("code_challenge_method") !== "S256" || !/^[\w-]{43}$/.test(q.get("code_challenge") ?? "")) return null;
    if (q.get("resource") && new URL(q.get("resource")).origin !== url.origin) return null;
    // A website is known by its address, and an app by the links it opens. Any other app is shown under its own word, as its own word.
    const scheme = schemeOf(back), host = scheme ? `the app on your device that opens ${scheme}:// links` : isHere(back) ? `the app on your device that calls itself ${app.name || "nothing"}` : new URL(back).hostname;
    return { app: app.id, back, host, name: scheme ? apps[scheme] ?? scheme : isHere(back) ? app.name || "An app" : nameOf(host), challenge: q.get("code_challenge"), state: q.get("state") };
  }
  authorize(q, url) {
    let a; try { a = this.check(q, url); } catch { a = null; }
    if (!a) return page("That link isn't right", "Go back to the app and start connecting again.", { status: 400 });
    if (!this.isOpen()) return page("The gate isn't expecting anyone", "On your Mac, open MacBridge, go to Setup and press Connect an agent. Then come back and reload this page.", { status: 403 });
    const hidden = [...q].map(([k, v]) => `<input type="hidden" name="${safe(k)}" value="${safe(v)}">`).join("");
    return page(`${a.name} wants to reach your Mac`, `It will come back to ${a.host}. If you didn't start this, close the page.`, { inside: `<form method="post" action="/authorize">${hidden}<button>Ask my Mac</button></form>` });
  }
  async askOwner(request, url) {
    if (request.headers.get("origin") !== url.origin) return page("That link isn't right", "Go back to the app and start connecting again.", { status: 400 });
    let a; try { a = this.check(new URLSearchParams(await small(request, 20_000)), url); } catch { a = null; }
    if (!a || !this.isOpen()) return page("That took too long", "On your Mac, press Connect an agent again, then start over in the app.", { status: 400 });
    if (this.joins.size) return page("One at a time", "Another app is waiting for your finger. Answer that one first.", { status: 409 });
    const ticket = secret(), number = String(10 + (crypto.getRandomValues(new Uint32Array(1))[0] % 90));
    this.joins.set(ticket, { a, asked: this.askMac({ t: "join", app: a.name, host: a.host, number }, 130) });
    setTimeout(() => this.joins.delete(ticket), 150_000);
    return page("Look at your Mac", `If the request there shows the same number, put your finger on the sensor.`, { number, wait: ticket });
  }
  async waitForOwner(request) {
    const ticket = await small(request, 200), join = this.joins.get(ticket);
    if (!join) return json({ no: "That took too long. Start over in the app." });
    const { yes, link, gone } = await join.asked;
    if (!this.joins.delete(ticket)) return json({ no: "That was already used. Start over in the app." });
    if (!yes) return json({ no: gone ? "Your Mac can't be reached. Wake it up, then start over in the app." : "It was turned away. Nothing changed." });
    const code = secret(), go = new URL(join.a.back);
    this.sql.exec("INSERT INTO codes VALUES(?, ?, ?, ?, ?, ?)", await hash(code), join.a.app, join.a.back, join.a.challenge, link, Date.now() + 60_000);
    go.searchParams.set("code", code); if (join.a.state !== null) go.searchParams.set("state", join.a.state);
    return json({ go: go.href });
  }
  async token(request) {
    const wrong = (error) => json({ error }, 400);
    let f; try { const t = await small(request, 20_000); f = new URLSearchParams(t.startsWith("{") ? JSON.parse(t) : t); } catch { return wrong("invalid_request"); }
    const app = f.get("client_id") ?? "";
    if (f.get("grant_type") === "authorization_code") {
      const h = await hash(f.get("code") ?? ""), proof = await hash(f.get("code_verifier") ?? "", "base64url");
      const c = this.row("DELETE FROM codes WHERE hash = ? RETURNING *", h); // one try only
      if (!c || c.until < Date.now() || c.app !== app || c.challenge !== proof || (f.get("redirect_uri") ?? c.back) !== c.back) return wrong("invalid_grant");
      return this.newKeys(app, c.link);
    }
    if (f.get("grant_type") === "refresh_token") {
      const h = await hash(f.get("refresh_token") ?? ""), k = this.row("SELECT * FROM keys WHERE hash = ? AND kind = 'renew' AND until > ?", h, Date.now());
      if (!k || k.app !== app) return wrong("invalid_grant");
      this.sql.exec("UPDATE keys SET until = min(until, ?) WHERE hash = ?", Date.now() + 600_000, h); // ten more minutes, in case the answer gets lost on the way
      return this.newKeys(app, k.link);
    }
    return wrong("unsupported_grant_type");
  }
  async newKeys(app, link) {
    const use = "mb_" + secret(), renew = "mr_" + secret(), [a, b] = [await hash(use), await hash(renew)];
    this.sql.exec("INSERT INTO keys VALUES(?, 'use', ?, ?, ?), (?, 'renew', ?, ?, ?)", a, app, link, Date.now() + day, b, app, link, Date.now() + 180 * day);
    return json({ access_token: use, token_type: "Bearer", expires_in: day / 1000, refresh_token: renew, scope: "mac" });
  }
  /** Once a day, forgets what's too old to matter. */
  async alarm() {
    const now = Date.now();
    this.sql.exec("DELETE FROM codes WHERE until < ?", now); this.sql.exec("DELETE FROM keys WHERE until < ?", now);
    this.sql.exec("DELETE FROM apps WHERE made < ? AND id NOT IN (SELECT app FROM keys)", now - day);
    if (this.row("SELECT 1 FROM apps LIMIT 1")) await this.ctx.storage.setAlarm(now + day);
  }
}

// ---- Small parts

const json = (o, status = 200, more = {}) => new Response(JSON.stringify(o), { status, headers: { "content-type": "application/json", "cache-control": "no-store", ...more } });
const stranger = (origin) => json({ error: "invalid_token" }, 401, { "www-authenticate": `Bearer resource_metadata="${origin}/.well-known/oauth-protected-resource/mcp"` });
function wellKnown(path, origin) {
  if (/^\/\.well-known\/oauth-protected-resource(\/mcp)?$/.test(path)) return json({ resource: `${origin}/mcp`, authorization_servers: [origin], bearer_methods_supported: ["header"], scopes_supported: ["mac"], resource_name: "MacBridge" });
  if (/^\/\.well-known\/(oauth-authorization-server|openid-configuration)(\/mcp)?$/.test(path))
    return json({ issuer: origin, authorization_endpoint: `${origin}/authorize`, token_endpoint: `${origin}/token`, registration_endpoint: `${origin}/register`, response_types_supported: ["code"], grant_types_supported: ["authorization_code", "refresh_token"], code_challenge_methods_supported: ["S256"], token_endpoint_auth_methods_supported: ["none"], scopes_supported: ["mac"] });
  return new Response("Not here", { status: 404 });
}
const isWeb = (u) => { try { const x = new URL(u); return x.protocol === "https:" && !x.username && !x.hash; } catch { return false; } };
/** An app on the computer where the page is open, such as Grok Bot or Claude Code. The code never leaves that computer. */
const isHere = (u) => { try { const x = new URL(u); return x.protocol === "http:" && ["localhost", "127.0.0.1", "[::1]"].includes(x.hostname) && !x.username && !x.password && !x.hash; } catch { return false; } };
/** The private link of an app on a phone or computer: "grokbot" for grokbot://mcp/oauth/callback. */
const schemeOf = (u) => { try { const x = new URL(u), s = x.protocol.slice(0, -1); return /^[a-z][a-z0-9.+-]{2,23}$/.test(s) && u.startsWith(`${s}://`) && !x.hash && !/^(https?|wss?|ftps?|file|data|blob|javascript|vbscript|about|mailto|tel|sms|view-source|filesystem|chrome.*|safari.*|x-.*|itms.*|prefs.*)$/.test(s) ? s : null; } catch { return null; } };
const portless = (u) => { const x = new URL(u); x.port = ""; return x.href; };
const nameOf = (host) => Object.entries(known).find(([h]) => host === h || host.endsWith("." + h))?.[1] ?? host;
const base64url = (b) => btoa(String.fromCharCode(...new Uint8Array(b))).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
const bytes = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
const secret = () => base64url(crypto.getRandomValues(new Uint8Array(32)));
async function hash(s, as = "hex") { const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)); return as === "hex" ? [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("") : base64url(d); }
const safe = (s) => String(s).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
/** The body as text, but never more than `most` bytes of it. */
async function small(request, most) {
  if (Number(request.headers.get("content-length") ?? 0) > most) throw new Error("too big");
  let size = 0; const parts = [];
  for await (const p of request.body ?? []) { size += p.byteLength; if (size > most) throw new Error("too big"); parts.push(p); }
  return new Response(new Blob(parts)).text();
}

/** The page that the owner puts on their phone's home screen, and the small files it needs. */
function phone({ pathname, searchParams }) {
  const code = /^\d{6}$/.test(searchParams.get("c") ?? "") ? searchParams.get("c") : "", nonce = secret();
  if (pathname === "/phone.webmanifest") return json({ id: "/phone", name: "MacBridge", short_name: "MacBridge", start_url: code ? `/phone?c=${code}` : "/phone", scope: "/phone", display: "standalone", background_color: "#050407", theme_color: "#050407", icons: [{ src: "/phone-icon.png", sizes: "512x512", type: "image/png" }] }, 200, { "content-type": "application/manifest+json" });
  if (pathname === "/phone-worker.js") return new Response(phoneWorker, { headers: { "content-type": "text/javascript", "cache-control": "no-cache", "x-content-type-options": "nosniff" } });
  if (pathname !== "/phone") return new Response("Not here", { status: 404 });
  return new Response(phonePage.replaceAll("NONCE", nonce).replace("CODE", code), { headers: {
    "content-type": "text/html; charset=utf-8", "cache-control": "no-store", "referrer-policy": "same-origin", "x-content-type-options": "nosniff",
    "content-security-policy": `default-src 'none'; style-src 'nonce-${nonce}'; script-src 'nonce-${nonce}'; connect-src 'self'; img-src 'self' data:; manifest-src 'self'; worker-src 'self'; form-action 'none'; frame-ancestors 'none'; base-uri 'none'` } });
}
// Newer iPhones show the message by themselves. This is for older ones and for Android.
const phoneWorker = `self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("push", (e) => { const n = e.data.json().notification; e.waitUntil(registration.showNotification(n.title, { body: n.body, tag: n.tag, icon: "/phone-icon.png" })); });
self.addEventListener("notificationclick", (e) => { e.notification.close(); e.waitUntil(clients.matchAll({ type: "window" }).then((w) => (w[0] ? w[0].focus() : clients.openWindow("/phone")))); });`;

function page(title, words, { inside = "", number, wait, status = 200 } = {}) {
  const nonce = secret();
  const script = wait ? `<script nonce="${nonce}">
    const say = (t, w) => { document.querySelector("h1").textContent = t; document.querySelector("p").textContent = w; document.body.className = "done"; };
    fetch("/authorize/wait", { method: "POST", body: ${JSON.stringify(wait)} }).then((r) => r.json()).then((a) => { if (a.go) { say("You're in", "Taking you back now."); const b = document.querySelector("a"); b.href = a.go; if (!/^https?:/.test(a.go)) b.hidden = false; location.replace(a.go); } else say("Not connected", a.no); }).catch(() => say("Not connected", "The connection dropped. Start over in the app."));
  </script>` : "";
  return new Response(`<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta name="color-scheme" content="dark"><title>MacBridge</title><link rel="icon" href="/icon.png"><style nonce="${nonce}">
    * { box-sizing: border-box; margin: 0 } body { min-height: 100svh; background: #050407; color: #f1edfb; font: 17px/1.5 system-ui, -apple-system, sans-serif; display: grid; place-content: center; justify-items: center; text-align: center; padding: 32px 24px; overflow: hidden }
    .moon { width: 208px; height: 208px; border-radius: 50%; background: linear-gradient(#f0e9ff, #c6affb); color: #4b1fb0; display: grid; place-content: center; font-size: 104px; font-weight: 500; font-variant-numeric: tabular-nums; letter-spacing: -.03em; transition: opacity .6s }
    .water { width: 208px; height: 74px; margin-top: 10px; display: grid; justify-items: center; align-content: start; gap: 8px } .water i { height: 4px; border-radius: 4px; background: #8766da } .water i:nth-child(1) { width: 92px; background: #d9cbff } .water i:nth-child(2) { width: 164px; background: #a588f0 } .water i:nth-child(3) { width: 124px } .water i:nth-child(4) { width: 188px; background: #4d3391 }
    ${wait ? ".water i { animation: drift 2.6s ease-in-out infinite alternate } .water i:nth-child(even) { animation-direction: alternate-reverse } @keyframes drift { to { transform: scaleX(.72) } }" : ""} .done .moon { opacity: .35 } .done .water i { animation: none; opacity: .35 }
    h1 { font-size: 30px; font-weight: 550; line-height: 1.2; letter-spacing: -.01em; margin-top: 26px; text-wrap: balance } p { color: #b3acc6; max-width: 26em; margin-top: 10px; text-wrap: pretty }
    button, a:not([hidden]) { display: grid; place-content: center; text-decoration: none; margin: 28px auto 0; height: 52px; padding: 0 34px; border: 0; border-radius: 14px; background: #e4d9ff; color: #1a0b38; font: inherit; font-weight: 650; cursor: pointer } button:hover, a:hover { background: #f0e9ff } button:focus-visible, a:focus-visible { outline: 3px solid #a366ff; outline-offset: 3px }
    @media (prefers-reduced-motion: reduce) { .water i { animation: none !important } }
  </style><body><div class="moon">${number ?? ""}</div><div class="water"><i></i><i></i><i></i><i></i></div><h1>${safe(title)}</h1><p>${safe(words)}</p>${inside}${wait ? "<a hidden>Go back to the app</a>" : ""}${script}</body></html>`, { status, headers: {
    "content-type": "text/html; charset=utf-8", "cache-control": "no-store", "referrer-policy": "same-origin", "x-content-type-options": "nosniff",
    "content-security-policy": `default-src 'none'; style-src 'nonce-${nonce}'; script-src 'nonce-${nonce}'; connect-src 'self'; img-src 'self'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'` } });
}
