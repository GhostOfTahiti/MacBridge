// Runs the address on this Mac with a pretend MacBridge behind it, then tries to get in without permission.
//   WRANGLER=<path to wrangler> node --test relay/test.mjs
import { spawn } from "node:child_process";
import { webcrypto as crypto } from "node:crypto";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { after, before, test } from "node:test";
import assert from "node:assert/strict";

const port = 8799, home = `http://localhost:${port}`, back = "https://chatgpt.com/connector/oauth/abc", dir = mkdtempSync(tmpdir() + "/macbridge-relay-");
const b64 = (b) => Buffer.from(b).toString("base64"), sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const pair = () => crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
const mine = await pair(), key = b64(await crypto.subtle.exportKey("raw", mine.publicKey));
let server, asked = [], links = [], yes = true, slow = 0;

/** A pretend MacBridge. Resolves to the socket once it's welcome, or to the reason it was turned away. */
function knock(keys = mine, change = (w) => w) {
  return new Promise((done) => {
    const ws = new WebSocket(`ws://localhost:${port}/mac`);
    ws.onclose = (e) => done(e.code);
    ws.onmessage = async ({ data }) => {
      const m = JSON.parse(data);
      if (m.t === "prove") ws.send(JSON.stringify({ t: "mac", sign: b64(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, keys.privateKey, Buffer.from(change(`macbridge|localhost:${port}|${m.nonce}`)))) }));
      if (m.t === "welcome") { ws.send(JSON.stringify({ t: "menu", version: "9", guide: "Hi", tools: [{ name: "read" }] })); done(ws); }
      if (m.t === "join") { asked.push(m); const link = "link-" + asked.length; if (yes) links.push(link); await sleep(slow); ws.send(JSON.stringify({ t: "answer", id: m.id, yes, link })); }
      if (m.t === "phone") ws.send(JSON.stringify({ t: "answer", id: m.id, result: { heard: m.say } }));
      if (m.t === "call") ws.send(JSON.stringify({ t: "answer", id: m.id, result: { content: [{ type: "text", text: `${m.link} ${m.tool} ${JSON.stringify(m.args)}` }], isError: false } }));
    };
  });
}
const open = (mac, seconds = 600) => (mac.send(JSON.stringify({ t: "open", until: Date.now() + seconds * 1000 })), sleep(80));
const post = (path, body, headers = {}) => fetch(home + path, { method: "POST", redirect: "manual", headers, body: typeof body === "string" || body instanceof URLSearchParams ? body : JSON.stringify(body) });
const register = (uris = [back], name = "x") => post("/register", { redirect_uris: uris, client_name: name });
const challenge = async (v) => Buffer.from(await crypto.subtle.digest("SHA-256", Buffer.from(v))).toString("base64url");
const proof = "p".repeat(50);
const query = async (id, more = {}) => new URLSearchParams({ response_type: "code", client_id: id, redirect_uri: back, code_challenge: await challenge(proof), code_challenge_method: "S256", state: "s&1", resource: home + "/mcp", ...more });
async function askOwner(id) {
  const html = await (await post("/authorize", await query(id), { origin: home })).text();
  const ticket = html.match(/body: "([\w-]+)"/)?.[1];
  return { html, ticket, answer: ticket ? await (await post("/authorize/wait", ticket)).json() : null };
}
const trade = (id, code, more = {}) => post("/token", new URLSearchParams({ grant_type: "authorization_code", client_id: id, code, redirect_uri: back, code_verifier: proof, ...more }));
async function letIn() { const id = (await (await register()).json()).client_id, { answer } = await askOwner(id); const code = new URL(answer.go).searchParams.get("code"); return { id, code, keys: await (await trade(id, code)).json() }; }
const mcp = (token, method, params, id = 1) => post("/mcp", { jsonrpc: "2.0", id, method, params }, { authorization: `Bearer ${token}` });

before(async () => {
  server = spawn(process.env.WRANGLER ?? "wrangler", ["dev", "--port", port, "--host", `localhost:${port}`, "--var", `MAC_KEY:${key}`, "--persist-to", dir, "--show-interactive-dev-session=false"], { cwd: import.meta.dirname, stdio: "pipe", detached: true, env: { ...process.env, WRANGLER_SEND_METRICS: "false", CI: "1" } });
  let log = ""; server.stdout.on("data", (d) => (log += d)); server.stderr.on("data", (d) => (log += d));
  for (let i = 0; i < 100; i++) { if (await fetch(home).then((r) => r.ok, () => false)) return; await sleep(200); }
  throw new Error(log);
});
after(() => { process.kill(-server.pid); rmSync(dir, { recursive: true, force: true }); });

test("only the real Mac can be the Mac", async () => {
  assert.equal(await knock(await pair()), 4003);
  assert.equal(await knock(mine, (w) => w.replace("localhost", "evil.com")), 4003);
  assert.equal(await knock(mine, () => "macbridge|x|y"), 4003);
});
test("nobody can start connecting until the owner asks for it", async () => {
  const mac = await knock();
  assert.equal((await register()).status, 403);
  await open(mac); const id = (await (await register()).json()).client_id; assert.ok(id);
  await open(mac, -1);
  assert.equal((await fetch(`${home}/authorize?${await query(id)}`)).status, 403);
  assert.equal((await askOwner(id)).ticket, undefined);
  assert.equal(asked.length, 0); mac.close();
});
test("an app gets in with the owner's finger, and only its own agent calls arrive", async () => {
  const mac = await knock(); await open(mac);
  const { id, code, keys } = await letIn();
  assert.match(asked.at(-1).number, /^\d\d$/); assert.equal(asked.at(-1).app, "ChatGPT"); assert.equal(asked.at(-1).host, "chatgpt.com");
  assert.equal((await (await mcp(keys.access_token, "initialize", { protocolVersion: "2025-06-18" })).json()).result.protocolVersion, "2025-06-18");
  assert.deepEqual((await (await mcp(keys.access_token, "tools/list")).json()).result.tools, [{ name: "read" }]);
  assert.equal((await (await mcp(keys.access_token, "tools/call", { name: "read", arguments: { a: 1 } })).json()).result.content[0].text, `${links.at(-1)} read {"a":1}`);
  assert.equal((await post("/mcp", { jsonrpc: "2.0", method: "notifications/initialized" }, { authorization: `Bearer ${keys.access_token}` })).status, 202);
  assert.equal((await trade(id, code)).status, 400, "a code works once");
  const next = await (await post("/token", new URLSearchParams({ grant_type: "refresh_token", client_id: id, refresh_token: keys.refresh_token }))).json();
  assert.equal((await mcp(next.access_token, "ping")).status, 200);
  assert.equal((await post("/token", new URLSearchParams({ grant_type: "refresh_token", client_id: "someone else", refresh_token: next.refresh_token }))).status, 400);
  assert.equal((await mcp(next.refresh_token, "ping")).status, 401, "a renewal key opens nothing");
  mac.send(JSON.stringify({ t: "links", links: [] })); await sleep(80);
  assert.equal((await mcp(next.access_token, "ping")).status, 401, "taken back on the Mac means out");
  assert.equal((await post("/token", new URLSearchParams({ grant_type: "refresh_token", client_id: id, refresh_token: next.refresh_token }))).status, 400);
  mac.close();
});
test("tricks don't work", async () => {
  const mac = await knock(); await open(mac);
  const id = (await (await register()).json()).client_id;
  for (const uris of [["http://chatgpt.com/x"], ["javascript:alert(1)"], ["https://a@b.com/"], [], ["https://x.com/#y"], ["http://localhost.evil.com/x"], ["http://localhost@evil.com/x"], ["http://127.0.0.1.evil.com/"], ["http://192.168.1.4/x"]]) assert.equal((await register(uris)).status, 400);
  for (const bad of [{ redirect_uri: "https://evil.com/" }, { redirect_uri: back + "/../x" }, { code_challenge_method: "plain" }, { code_challenge: "" }, { client_id: "nope" }, { resource: "https://evil.com/mcp" }, { response_type: "token" }]) assert.equal((await fetch(`${home}/authorize?${await query(id, bad)}`)).status, 400, JSON.stringify(bad));
  assert.equal((await post("/authorize", await query(id), { origin: "https://evil.com" })).status, 400);
  assert.equal((await post("/authorize", await query(id))).status, 400);
  // With "no-referrer", browsers hide where a button press came from, and the owner's own press would be refused.
  assert.equal((await fetch(`${home}/authorize?${await query(id)}`)).headers.get("referrer-policy"), "same-origin");
  const evil = await (await fetch(`${home}/authorize?${await query(id, { state: `"><script>alert(1)</script>` })}`)).text();
  assert.ok(!evil.includes("<script>alert"));
  let { answer } = await askOwner(id); const code = new URL(answer.go).searchParams.get("code");
  assert.equal(new URL(answer.go).searchParams.get("state"), "s&1"); assert.equal(new URL(answer.go).host, "chatgpt.com");
  assert.equal((await trade(id, code, { code_verifier: "q".repeat(50) })).status, 400); assert.equal((await trade(id, code)).status, 400, "a wrong try burns the code");
  for (const t of ["", "mb_", "mb_" + "A".repeat(43), "mb_' OR 1=1 --"]) assert.equal((await mcp(t, "ping")).status, 401);
  assert.equal((await fetch(home + "/mcp")).status, 401);
  yes = false; ({ answer } = await askOwner(id)); assert.ok(answer.no); assert.ok(!answer.go); yes = true;
  slow = 700; const first = askOwner(id); await sleep(300); assert.match((await askOwner(id)).html, /One at a time/); assert.ok((await first).answer.go); slow = 0;
  mac.close();
});
test("an app on the owner's computer gets in, under its own word", async () => {
  const mac = await knock(); await open(mac); const here = "http://localhost:8787/callback";
  const id = (await (await register([here], 'Grok Bot"<b>')).json()).client_id, go = async (to) => {
    const html = await (await post("/authorize", await query(id, { redirect_uri: to }), { origin: home })).text(), ticket = html.match(/body: "([\w-]+)"/)?.[1];
    return ticket ? (await (await post("/authorize/wait", ticket)).json()).go : null;
  };
  assert.match(await go(here), /^http:\/\/localhost:8787\/callback\?code=/);
  assert.equal(asked.at(-1).app, "Grok Botb"); assert.equal(asked.at(-1).host, "the app on your device that calls itself Grok Botb");
  assert.match(await go("http://localhost:50123/callback"), /^http:\/\/localhost:50123\/callback\?code=/);
  assert.equal(await go("http://localhost:8787/other"), null); assert.equal(await go("https://chatgpt.com/callback"), null);
  const phone = "grokbot://mcp/oauth/callback", pid = (await (await register([phone], "Something else")).json()).client_id;
  const html = await (await post("/authorize", await query(pid, { redirect_uri: phone }), { origin: home })).text();
  assert.match((await (await post("/authorize/wait", html.match(/body: "([\w-]+)"/)[1])).json()).go, /^grokbot:\/\/mcp\/oauth\/callback\?code=[\w-]+&state=s%261$/);
  assert.equal(asked.at(-1).app, "Grok Bot"); assert.equal(asked.at(-1).host, "the app on your device that opens grokbot:// links");
  for (const u of ["javascript://x/%0aalert(1)", "data://x", "file:///etc", "blob://x", "intent", "grokbot:x", "x-apple.systempreferences://x", "ftp://x", "ws://x", "grokbot://x#y"]) assert.equal((await register([u])).status, 400, u);
  assert.equal((await fetch(home + "/icon.png")).headers.get("content-type"), "image/png");
  mac.close();
});
test("a sleeping Mac says so, and a new connection replaces the old one", async () => {
  const mac = await knock(); await open(mac); const { keys } = await letIn();
  const closed = new Promise((r) => (mac.onclose = (e) => r(e.code))), again = await knock();
  assert.equal(await closed, 4000);
  assert.equal((await (await mcp(keys.access_token, "tools/call", { name: "read" })).json()).result.isError, false);
  again.close(); await sleep(200);
  const r = (await (await mcp(keys.access_token, "tools/call", { name: "read" })).json()).result;
  assert.ok(r.isError); assert.match(r.content[0].text, /can't be reached/);
  assert.equal((await (await mcp(keys.access_token, "tools/list")).json()).result.tools.length, 1);
});
test("a phone only gets through with its own word, or while the owner is adding one", async () => {
  const mac = await knock(), word = "w".repeat(43), mark = Buffer.from(await crypto.subtle.digest("SHA-256", Buffer.from(word))).toString("hex");
  const say = (m, from = home) => post("/phone", m, { origin: from }), phones = (known, until = 0) => (mac.send(JSON.stringify({ t: "phones", known, until })), sleep(80));
  await phones([]);
  assert.equal((await say({ do: "hello", code: "123456" })).status, 401, "nobody is being added");
  assert.equal((await say({ do: "list", key: word })).status, 401);
  await phones([mark], Date.now() + 60_000);
  assert.deepEqual((await (await say({ do: "hello", code: "123456" })).json()).heard, { do: "hello", code: "123456" });
  assert.equal((await (await say({ do: "list", key: word })).json()).heard.do, "list");
  for (const m of [{ do: "list", key: word + "x" }, { do: "list", key: mark }, { do: "list" }, { do: "list", key: [word] }, null, "x"]) assert.ok((await say(m)).status >= 400, JSON.stringify(m));
  assert.equal((await say({ do: "list", key: word }, "https://evil.com")).status, 403);
  await phones([]); assert.equal((await say({ do: "list", key: word })).status, 401, "removed on the Mac means out");
  await phones([mark]); mac.close(); await sleep(150); assert.deepEqual(await (await say({ do: "list", key: word })).json(), { gone: true });
});
test("the phone page and what it needs", async () => {
  const r = await fetch(home + "/phone?c=482913"), html = await r.text(), rules = r.headers.get("content-security-policy"), nonce = rules.match(/script-src 'nonce-([\w-]+)'/)[1];
  assert.ok(html.includes(`<script nonce="${nonce}">`)); assert.ok(html.includes("/phone.webmanifest?c=482913")); assert.ok(!html.includes("NONCE")); assert.match(rules, /default-src 'none'/);
  for (const bad of ['"><script>', "48291", "4829133", "482913'"]) assert.ok((await (await fetch(`${home}/phone?c=${encodeURIComponent(bad)}`)).text()).includes('/phone.webmanifest?c="'));
  const m = await (await fetch(home + "/phone.webmanifest?c=482913")).json(); assert.equal(m.start_url, "/phone?c=482913"); assert.equal(m.display, "standalone");
  assert.equal((await fetch(home + "/phone-worker.js")).headers.get("content-type"), "text/javascript");
  for (const f of ["/phone-icon.png", "/phone-gate.png"]) assert.equal((await fetch(home + f)).headers.get("content-type"), "image/png");
  assert.equal((await fetch(home + "/phone/x")).status, 404);
});
