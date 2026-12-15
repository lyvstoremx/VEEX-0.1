// VEEX · worker sin planes — gratis con pases y anuncios, revendedores, anti-link, promos
// App: /health /diag /state /validate /session /catalog /pkg/<n> /pass/redeem /pass/claim
// Bot: panel admin, gratis con anuncios, revendedores, moderación, bienvenidas, promos

const APP_SECRET = "VEEX-APP-K3X9";
const ADMIN_ID = "8426713423";
const CANAL = "@levibrouhs";
const GRUPO_URL = "https://t.me/brouhscheat";
const CONTACT = "https://t.me/levibrouh";
const BOT = "https://t.me/Brouhsresellers_bot";
const BASE = "https://veeex-gate.lyvstoremxweb.workers.dev";
const MASTER_FALLBACK = "LEVI-9F4K-2XQ7-R3MZ";
const TOKEN_FALLBACK = "9265451183:AAGkhPWPfqZRDg1lEx6a5qiOXk1XCEaaNhM";

const HOURS = { 3: 6, 6: 12, 12: 24 };
const ADS = { 3: 2, 6: 5, 12: 10 };

const FREE_RE = /^VEEX-FREE-(\d+)HRS-[A-Z0-9]{4}-[A-Z0-9]{4}$/;
const PAID_RE = /^VEEX(?:-[A-Z0-9]{4}){5}$/;

// ---------- utilidades ----------

const json = (o, s = 200) =>
  new Response(JSON.stringify(o), { status: s, headers: { "content-type": "application/json" } });

const kb = (rows) => ({ inline_keyboard: rows });
const backRow = (target) => [{ text: "◀️ Volver", callback_data: target }];
const contactRow = () => [{ text: "📞 Contacto", url: CONTACT }];

function block(n) {
  const abc = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  const buf = crypto.getRandomValues(new Uint8Array(n));
  let out = "";
  for (let i = 0; i < n; i++) out += abc[buf[i] % abc.length];
  return out;
}

function left(ms) {
  if (!ms) return "permanente";
  const d = Math.max(0, ms - Date.now());
  const dd = Math.floor(d / 86400000);
  const hh = Math.floor((d % 86400000) / 3600000);
  const mm = Math.floor((d % 3600000) / 60000);
  if (dd) return `${dd}d ${hh}h`;
  if (hh) return `${hh}h ${mm}m`;
  return `${mm}m`;
}

function parseDur(txt) {
  const m = /^(\d+)([hd])$/.exec((txt || "").trim());
  if (!m) return 0;
  const n = parseInt(m[1], 10);
  return m[2] === "h" ? n * 3600000 : n * 86400000;
}

const tokenOf = (env) => env.BOT_TOKEN || TOKEN_FALLBACK;
const masterOf = (env) => env.MASTER || MASTER_FALLBACK;
const adminOf = (env) => String(env.ADMIN_ID || env.ADMIN || ADMIN_ID);

async function tg(env, method, body) {
  const res = await fetch(`https://api.telegram.org/bot${tokenOf(env)}/${method}`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(body)
  });
  return res.json().catch(() => null);
}

const send = (env, chat, text, keyboard) =>
  tg(env, "sendMessage", {
    chat_id: chat,
    text,
    parse_mode: "HTML",
    link_preview_options: { is_disabled: true },
    ...(keyboard ? { reply_markup: keyboard } : {})
  });

const edit = (env, chat, mid, text, keyboard) =>
  mid
    ? tg(env, "editMessageText", {
        chat_id: chat,
        message_id: mid,
        text,
        parse_mode: "HTML",
        link_preview_options: { is_disabled: true },
        ...(keyboard ? { reply_markup: keyboard } : {})
      })
    : send(env, chat, text, keyboard);

const ack = (env, id, text) =>
  tg(env, "answerCallbackQuery", { callback_query_id: id, ...(text ? { text } : {}) });

async function state(env) {
  const base = { maintenance: false, message: "", minVersion: 0 };
  const raw = await env.KEYS_KV.get("state");
  if (!raw) return base;
  try {
    return { ...base, ...JSON.parse(raw) };
  } catch {
    return base;
  }
}

async function versionOk(env, v) {
  const s = await state(env);
  return Number(v || 0) >= Number(s.minVersion || 0);
}

// ---------- master ----------

async function masterBind(env, hwid) {
  const cur = await env.KEYS_KV.get("master:hwid");
  if (!cur) {
    await env.KEYS_KV.put("master:hwid", hwid);
    return { ok: true };
  }
  if (cur === hwid) return { ok: true };
  return { ok: false, reason: "device_mismatch" };
}

// ---------- keys ----------

function kindOf(env, key) {
  const k = (key || "").trim().toUpperCase();
  if (k === masterOf(env)) return "master";
  if (FREE_RE.test(k)) return "free";
  if (PAID_RE.test(k)) return "paid";
  return null;
}

function hoursOf(key) {
  const m = FREE_RE.exec((key || "").trim().toUpperCase());
  return m ? Number(m[1]) : 0;
}

async function readKey(env, key) {
  const raw = (await env.KEYS_KV.get(key)) || (await env.KEYS_KV.get(`k:${key}`));
  if (!raw) return null;
  try {
    return JSON.parse(raw);
  } catch {
    return null;
  }
}

async function putKey(env, key, info) {
  await env.KEYS_KV.put(key, JSON.stringify(info));
}

async function delKey(env, key) {
  await env.KEYS_KV.delete(key);
  await env.KEYS_KV.delete(`k:${key}`);
}

async function allKeys(env) {
  const a = await env.KEYS_KV.list({ limit: 1000, prefix: "VEEX-" });
  const b = await env.KEYS_KV.list({ limit: 1000, prefix: "k:VEEX-" });
  const out = new Set(a.keys.map((x) => x.name));
  for (const x of b.keys) out.add(x.name.slice(2));
  return [...out];
}

async function createKey(env, opts, by) {
  const key = opts.free
    ? `VEEX-FREE-${opts.hours}HRS-${block(4)}-${block(4)}`
    : `VEEX-${block(4)}-${block(4)}-${block(4)}-${block(4)}-${block(4)}`;
  await putKey(env, key, {
    exp: opts.dur ? Date.now() + opts.dur : 0,
    dur: opts.dur || 0,
    free: !!opts.free,
    by: String(by || 0),
    created: Date.now()
  });
  return key;
}

async function resetKey(env, key) {
  const info = await readKey(env, key);
  if (!info) return false;
  info.exp = info.dur ? Date.now() + info.dur : 0;
  await putKey(env, key, info);
  return true;
}

// ---------- acceso ----------

async function isReseller(env, id) {
  const raw = await env.KEYS_KV.get(`res:${id}`);
  if (!raw) return false;
  try {
    const info = JSON.parse(raw);
    return !info.exp || info.exp > Date.now();
  } catch {
    return false;
  }
}

async function role(env, id) {
  const ids = [env.ADMIN_ID, env.ADMIN, ADMIN_ID].filter(Boolean).map(String);
  if (ids.includes(String(id))) return "admin";
  if (await isReseller(env, id)) return "reseller";
  return "user";
}

async function inChat(env, chatId, userId) {
  if (!chatId) return false;
  const r = await tg(env, "getChatMember", { chat_id: chatId, user_id: userId });
  const st = r?.result?.status;
  return st === "creator" || st === "administrator" || st === "member";
}

// ---------- menús ----------

const WELCOME = `🖤 <b>VEEX</b>

🎬 Key gratis · mira anuncios
💳 Comprar · sin anuncios

Elige:`;

function publicKb() {
  return kb([
    [{ text: "🆓 KEY GRATIS", callback_data: "gratis" }],
    [{ text: "💳 COMPRAR KEY", url: CONTACT }],
    [{ text: "🤝 SER REVENDEDOR", url: CONTACT }],
    [{ text: "📢 CANAL", url: "https://t.me/levibrouhs" }],
    contactRow()
  ]);
}

function adminKb() {
  return kb([
    [{ text: "🔑 Generar key", callback_data: "g" }, { text: "📋 Keys", callback_data: "k:0" }],
    [{ text: "🔍 Buscar key", callback_data: "search" }, { text: "🛡 Master", callback_data: "master" }],
    [{ text: "🆓 Gratis manual", callback_data: "f" }, { text: "📊 Stats", callback_data: "stats" }],
    [{ text: "👥 Revendedores", callback_data: "rev" }, { text: "📣 Promos", callback_data: "promo" }],
    [{ text: "📦 Subir parche", callback_data: "up" }, { text: "⏸ Estado", callback_data: "toggle" }],
    contactRow()
  ]);
}

const RES_TEXT = `🤝 <b>VEEX · REVENDEDOR</b>

Crea keys de 1h, 6h, 24h, 7d o 30d.
Puedes resetearlas y borrarlas.`;

function resKb() {
  return kb([
    [{ text: "1 HORA", callback_data: "rg:1h" }, { text: "6 HORAS", callback_data: "rg:6h" }],
    [{ text: "24 HORAS", callback_data: "rg:24h" }, { text: "7 DÍAS", callback_data: "rg:7d" }],
    [{ text: "30 DÍAS", callback_data: "rg:30d" }],
    [{ text: "📋 Mis keys", callback_data: "rk:0" }],
    contactRow()
  ]);
}

async function menu(env, chat, mid) {
  const r = await role(env, chat);
  if (r === "admin") {
    const s = await state(env);
    const cab = `🖤 VEEX · ADMIN\nEstado: ${s.maintenance ? "⏸ cerrada" : "▶️ abierta"} · min v${s.minVersion || 0}`;
    return edit(env, chat, mid, cab, adminKb());
  }
  if (r === "reseller") return edit(env, chat, mid, RES_TEXT, resKb());
  return edit(env, chat, mid, WELCOME, publicKb());
}

// ---------- key gratis ----------

async function freeScreen(env, chat, mid) {
  const id = chat;
  const okCanal = await inChat(env, env.CANAL || CANAL, id);
  const okGrupo = await inChat(env, env.GRUPO, id);

  if (!okCanal || !okGrupo) {
    const faltan = [];
    if (!okCanal) faltan.push("el canal");
    if (!okGrupo) faltan.push("el grupo");
    return edit(
      env,
      chat,
      mid,
      `Para la key gratis necesitas estar en ${faltan.join(" y ")}.\n\nEntra y vuelve a intentar.`,
      kb([
        [{ text: "📢 CANAL", url: "https://t.me/levibrouhs" }],
        [{ text: "💬 GRUPO", url: GRUPO_URL }],
        [{ text: "✅ YA ESTOY", callback_data: "gratis" }],
        backRow("m")
      ])
    );
  }

  const cd = Number((await env.KEYS_KV.get(`cd:${id}`)) || 0);
  if (cd > Date.now()) {
    const min = Math.ceil((cd - Date.now()) / 60000);
    return edit(
      env,
      chat,
      mid,
      `Ya reclamaste.\nVuelve en <b>${Math.floor(min / 60)}h ${min % 60}m</b>.`,
      kb([backRow("m")])
    );
  }

  return edit(
    env,
    chat,
    mid,
    "Elige cuánto quieres:\n\n3h · 2 anuncios\n6h · 5 anuncios\n12h · 10 anuncios",
    kb([
      [{ text: "3 HORAS", callback_data: "ga:3" }],
      [{ text: "6 HORAS", callback_data: "ga:6" }],
      [{ text: "12 HORAS", callback_data: "ga:12" }],
      backRow("m")
    ])
  );
}

async function issuePass(env, id, hours) {
  const pass = block(20).toLowerCase();
  await env.KEYS_KV.put(`pass:${pass}`, JSON.stringify({ id, hours, exp: Date.now() + 900000 }));
  return pass;
}

async function redeemPass(env, pass) {
  const raw = await env.KEYS_KV.get(`pass:${pass}`);
  if (!raw) return { ok: false, reason: "pass" };
  let info;
  try {
    info = JSON.parse(raw);
  } catch {
    return { ok: false, reason: "pass" };
  }
  if (info.exp < Date.now()) {
    await env.KEYS_KV.delete(`pass:${pass}`);
    return { ok: false, reason: "expired" };
  }
  const okCanal = await inChat(env, env.CANAL || CANAL, info.id);
  const okGrupo = await inChat(env, env.GRUPO, info.id);
  if (!okCanal || !okGrupo) return { ok: false, reason: "membership" };

  const hours = Number(info.hours);
  const key = await createKey(env, { dur: hours * 3600000, hours, free: true }, info.id);
  await env.KEYS_KV.delete(`pass:${pass}`);
  await env.KEYS_KV.put(`cd:${info.id}`, String(Date.now() + (HOURS[hours] || 24) * 3600000));
  return { ok: true, key, hours };
}

// ---------- keys: detalle ----------

async function keyDetail(env, chat, mid, key, back) {
  const info = await readKey(env, key);
  if (!info) return edit(env, chat, mid, "No existe.", kb([backRow(back)]));
  const r = await role(env, chat);
  const puede = r === "admin" || info.by === String(chat);
  const rows = [];
  if (puede) {
    rows.push([{ text: "♻️ Reset", callback_data: `rst:${key}` }]);
    rows.push([{ text: "🗑 Eliminar", callback_data: `x:${key}` }]);
  }
  rows.push(backRow(back));
  return edit(
    env,
    chat,
    mid,
    `<code>${key}</code>\n${info.free ? "gratis" : "paga"} · ${left(info.exp)}`,
    kb(rows)
  );
}

async function keysList(env, chat, mid, page) {
  const p = Math.max(0, Number(page) || 0);
  const names = (await allKeys(env)).reverse();
  const slice = names.slice(p * 10, p * 10 + 10);
  if (!slice.length) return edit(env, chat, mid, "Sin keys.", kb([backRow("m")]));
  const rows = slice.map((k) => [{ text: k, callback_data: `d:${k}` }]);
  const nav = [];
  if (p > 0) nav.push({ text: "‹", callback_data: `k:${p - 1}` });
  if (names.length > (p + 1) * 10) nav.push({ text: "›", callback_data: `k:${p + 1}` });
  if (nav.length) rows.push(nav);
  rows.push(backRow("m"));
  return edit(env, chat, mid, `Keys: ${names.length} · pág ${p + 1}`, kb(rows));
}

async function resKeys(env, chat, mid, page) {
  const p = Math.max(0, Number(page) || 0);
  const mias = [];
  for (const k of await allKeys(env)) {
    const info = await readKey(env, k);
    if (info && info.by === String(chat)) mias.push(k);
  }
  const slice = mias.reverse().slice(p * 10, p * 10 + 10);
  if (!slice.length) return edit(env, chat, mid, "Todavía no has creado keys.", kb([backRow("m")]));
  const rows = slice.map((k) => [{ text: k, callback_data: `d:${k}` }]);
  const nav = [];
  if (p > 0) nav.push({ text: "‹", callback_data: `rk:${p - 1}` });
  if (mias.length > (p + 1) * 10) nav.push({ text: "›", callback_data: `rk:${p + 1}` });
  if (nav.length) rows.push(nav);
  rows.push(backRow("m"));
  return edit(env, chat, mid, `Tus keys: ${mias.length} · pág ${p + 1}`, kb(rows));
}

async function stats(env) {
  const todas = await allKeys(env);
  let vivas = 0;
  let gratis = 0;
  for (const k of todas) {
    const info = await readKey(env, k);
    if (!info) continue;
    if (!info.exp || info.exp > Date.now()) {
      vivas++;
      if (info.free) gratis++;
    }
  }
  const res = await env.KEYS_KV.list({ limit: 1000, prefix: "res:" });
  const s = await state(env);
  return `📊 <b>Stats</b>\n\nKeys vivas: ${vivas}\nDe esas gratis: ${gratis}\nTotal registradas: ${todas.length}\nRevendedores: ${res.keys.length}\nminVersion: ${s.minVersion || 0}`;
}

// ---------- revendedores ----------

async function revList(env, chat, mid) {
  const list = await env.KEYS_KV.list({ limit: 1000, prefix: "res:" });
  const rows = list.keys.slice(0, 20).map((e) => [
    { text: e.name.replace("res:", ""), callback_data: `rv:${e.name.replace("res:", "")}` }
  ]);
  rows.push([{ text: "➕ Añadir por ID", callback_data: "revadd" }]);
  rows.push(backRow("m"));
  return edit(env, chat, mid, `Revendedores: ${list.keys.length}`, kb(rows));
}

async function revDetail(env, chat, mid, id) {
  const raw = await env.KEYS_KV.get(`res:${id}`);
  if (!raw) return edit(env, chat, mid, "No existe.", kb([backRow("rev")]));
  let info = {};
  try {
    info = JSON.parse(raw);
  } catch {}
  return edit(
    env,
    chat,
    mid,
    `👤 <code>${id}</code>\nRestante: ${left(info.exp)}`,
    kb([
      [{ text: "🚫 Banear sus keys", callback_data: `rvb:${id}` }],
      [{ text: "🗑 Quitar", callback_data: `rvx:${id}` }],
      backRow("rev")
    ])
  );
}

async function banKeys(env, id) {
  let n = 0;
  for (const k of await allKeys(env)) {
    const info = await readKey(env, k);
    if (!info) continue;
    if (String(info.by) !== String(id)) continue;
    await delKey(env, k);
    n++;
  }
  return n;
}

// ---------- grupo ----------

async function onGroup(env, msg) {
  const chat = msg.chat.id;
  const user = msg.from;
  if (!user || user.is_bot) return;

  const member = await tg(env, "getChatMember", { chat_id: chat, user_id: user.id });
  const st = member?.result?.status;
  if (st === "creator" || st === "administrator") return;

  const text = msg.text || msg.caption || "";
  const link =
    msg.entities?.some((e) => e.type === "url" || e.type === "text_link") ||
    /(https?:\/\/|www\.|t\.me\/|@[a-zA-Z0-9_]{4,})/i.test(text);
  if (!link) return;

  await tg(env, "deleteMessage", { chat_id: chat, message_id: msg.message_id });

  const key = `warn:${chat}:${user.id}`;
  const n = Number((await env.KEYS_KV.get(key)) || 0) + 1;
  const men = `<a href="tg://user?id=${user.id}">${user.first_name}</a>`;

  if (n <= 3) {
    await env.KEYS_KV.put(key, String(n), { expirationTtl: 86400 });
    const aviso =
      n === 3
        ? `⚠️ ${men}, último aviso. Al siguiente enlace te expulso.`
        : `⚠️ ${men}, no se permiten enlaces. Aviso ${n}/3.`;
    const r = await send(env, chat, aviso, null);
    const mid = r?.result?.message_id;
    if (mid) setTimeout(() => tg(env, "deleteMessage", { chat_id: chat, message_id: mid }), 12000);
    return;
  }

  await env.KEYS_KV.delete(key);
  await tg(env, "banChatMember", { chat_id: chat, user_id: user.id });
  await tg(env, "unbanChatMember", { chat_id: chat, user_id: user.id, only_if_banned: true });
  const r = await send(env, chat, `🚫 ${men} expulsado por enlaces.`, null);
  const mid = r?.result?.message_id;
  if (mid) setTimeout(() => tg(env, "deleteMessage", { chat_id: chat, message_id: mid }), 12000);
}

async function onJoin(env, msg) {
  const chat = msg.chat.id;
  for (const u of msg.new_chat_members || []) {
    if (u.is_bot) continue;
    const men = `<a href="tg://user?id=${u.id}">${u.first_name}</a>`;
    const r = await send(
      env,
      chat,
      `👋 ${men}\n\n👉 @Brouhsresellers_bot`,
      kb([[{ text: "ABRIR BOT", url: `${BOT}?start=gratis` }]])
    );
    const mid = r?.result?.message_id;
    if (mid) setTimeout(() => tg(env, "deleteMessage", { chat_id: chat, message_id: mid }), 20000);
  }
}

// ---------- promos ----------

async function promoConfig(env) {
  const base = { on: true, hours: 6, dest: "ambos" };
  const raw = await env.KEYS_KV.get("promo:cfg");
  if (!raw) return base;
  try {
    return { ...base, ...JSON.parse(raw) };
  } catch {
    return base;
  }
}

async function promoList(env) {
  const raw = await env.KEYS_KV.get("promo:list");
  if (!raw) return [];
  try {
    return JSON.parse(raw);
  } catch {
    return [];
  }
}

async function promoSend(env, text) {
  const cfg = await promoConfig(env);
  const destinos =
    cfg.dest === "ambos" ? [CANAL, env.GRUPO] : cfg.dest === "grupo" ? [env.GRUPO] : [CANAL];
  for (const d of destinos) {
    if (!d) continue;
    await send(env, d, text, kb([[{ text: "🆓 SACAR KEY", url: BOT }]]));
  }
}

async function promoRun(env) {
  const cfg = await promoConfig(env);
  if (!cfg.on) return;
  const at = Number((await env.KEYS_KV.get("promo:at")) || 0);
  if (Date.now() - at < cfg.hours * 3600000) return;

  const list = await promoList(env);
  if (!list.length) return;

  const last = Number((await env.KEYS_KV.get("promo:last")) || -1);
  let i = Math.floor(Math.random() * list.length);
  if (list.length > 1 && i === last) i = (i + 1) % list.length;
  await env.KEYS_KV.put("promo:last", String(i));
  await env.KEYS_KV.put("promo:at", String(Date.now()));
  await promoSend(env, list[i]);
}

async function promoPanel(env, chat, mid) {
  const cfg = await promoConfig(env);
  const list = await promoList(env);
  return edit(
    env,
    chat,
    mid,
    `📣 <b>Promos</b>\n\nEstado: ${cfg.on ? "▶️ ON" : "⏸ OFF"}\nCada: ${cfg.hours}h\nDestino: ${cfg.dest}\nTextos: ${list.length}`,
    kb([
      [
        { text: cfg.on ? "⏸ Apagar" : "▶️ Encender", callback_data: cfg.on ? "p:off" : "p:on" },
        { text: "🧪 Probar", callback_data: "p:test" }
      ],
      [
        { text: "📢 Canal", callback_data: "p:canal" },
        { text: "💬 Grupo", callback_data: "p:grupo" },
        { text: "🔀 Ambos", callback_data: "p:ambos" }
      ],
      [{ text: "−1h", callback_data: "p:menos" }, { text: "+1h", callback_data: "p:mas" }],
      [
        { text: "➕ Añadir texto", callback_data: "p:add" },
        { text: "📋 Ver textos", callback_data: "p:list" }
      ],
      backRow("m")
    ])
  );
}

// ---------- página de anuncios ----------

function adPage(error, ads, pass) {
  const html = `<!doctype html><html lang="es"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>VEEX · key gratis</title>
<style>
*{box-sizing:border-box}
body{margin:0;background:#000;color:#fff;font:16px/1.5 -apple-system,system-ui,sans-serif;display:flex;flex-direction:column;align-items:center;justify-content:center;min-height:100vh;padding:24px;text-align:center}
h1{font-size:20px;letter-spacing:.18em;font-weight:800;margin:0 0 6px}
p{color:#9a9a9a;margin:0 0 20px;font-size:14px}
#n{font-size:56px;font-weight:800;margin:8px 0 4px}
#ad{width:100%;max-width:420px;min-height:120px;border:1px solid #222;border-radius:14px;display:flex;align-items:center;justify-content:center;color:#444;font-size:12px;margin:0 0 18px}
#key{font:600 15px ui-monospace,monospace;background:#111;border:1px solid #262626;border-radius:12px;padding:16px;width:100%;max-width:420px;word-break:break-all;display:none;margin-bottom:16px}
#btn{background:#fff;color:#000;border:0;border-radius:12px;padding:16px 28px;font-weight:800;letter-spacing:.1em;font-size:14px;width:100%;max-width:420px}
#btn:disabled{background:#1a1a1a;color:#555}
</style>
<body>
<h1>VEEX</h1>
${error ? `<p>${error}</p>` : `<p id="sub">Anuncio <b id="cur">1</b> de ${ads}</p>`}
<div id="ad">anuncio</div>
<div id="n">${error ? "—" : "15"}</div>
<button id="btn" disabled>ESPERA</button>
<div id="key"></div>
<script>
const pass=${JSON.stringify(pass)}, total=${error ? 0 : ads};
let cur=0, left=15;
const n=document.getElementById("n"), btn=document.getElementById("btn"),
curEl=document.getElementById("cur"), sub=document.getElementById("sub"), ad=document.getElementById("ad");
function tick(){
  if(!total) return;
  n.textContent=left;
  if(left>0){ left--; setTimeout(tick,1000); return; }
  cur++;
  if(cur<total){ left=15; curEl.textContent=cur+1; ad.textContent="anuncio "+(cur+1); tick(); return; }
  sub.textContent="Listo"; n.textContent="✓";
  btn.disabled=false; btn.textContent="VER MI KEY";
}
tick();
btn.onclick=async()=>{
  btn.disabled=true; btn.textContent="...";
  const r=await fetch("/pass/claim?p="+pass);
  const d=await r.json().catch(()=>({}));
  if(!d.ok){ btn.textContent="ERROR"; sub.textContent=d.reason||"falló"; return; }
  const k=document.getElementById("key");
  k.style.display="block"; k.textContent=d.key;
  btn.textContent="COPIAR"; btn.disabled=false;
  btn.onclick=()=>{navigator.clipboard.writeText(d.key); btn.textContent="COPIADO";};
};
</script>
</body></html>`;
  return new Response(html, { headers: { "content-type": "text/html; charset=utf-8" } });
}

// ---------- callbacks ----------

async function onCallback(env, cq) {
  const chat = cq.message.chat.id;
  const mid = cq.message.message_id;
  const data = cq.data || "";
  const r = await role(env, chat);
  const [head, a] = data.split(":");
  await ack(env, cq.id);

  if (data === "m") return menu(env, chat, mid);
  if (data === "gratis") return freeScreen(env, chat, mid);

  if (head === "ga") {
    const hours = Number(a);
    if (!HOURS[hours]) return edit(env, chat, mid, "Duración inválida.", kb([backRow("gratis")]));
    const pass = await issuePass(env, chat, hours);
    return edit(
      env,
      chat,
      mid,
      `🎬 <b>${hours} horas · ${ADS[hours]} anuncios</b>\n\nTu pase:\n<code>${pass}</code>\n\nVale 15 minutos. Se gasta al canjearlo.`,
      kb([[{ text: "CANJEAR", url: `${BASE}/pass/redeem?p=${pass}` }], backRow("gratis")])
    );
  }

  if (head === "d") return keyDetail(env, chat, mid, data.slice(2), r === "reseller" ? "rk:0" : "k:0");

  if (head === "rst") {
    const ok = await resetKey(env, data.slice(4));
    return edit(
      env,
      chat,
      mid,
      ok ? "♻️ Key reseteada." : "No existe.",
      kb([backRow(r === "reseller" ? "rk:0" : "k:0")])
    );
  }

  if (head === "x") {
    await delKey(env, data.slice(2));
    return edit(env, chat, mid, "🗑 Eliminada.", kb([backRow(r === "reseller" ? "rk:0" : "k:0")]));
  }

  if (r === "reseller" && head === "rg") {
    const ms = parseDur(a);
    if (!ms) return edit(env, chat, mid, "Duración inválida.", kb([backRow("m")]));
    const key = await createKey(env, { dur: ms }, chat);
    return edit(env, chat, mid, `✅ <code>${key}</code>`, kb([backRow("m")]));
  }

  if (r === "reseller" && head === "rk") return resKeys(env, chat, mid, a);

  if (r === "admin") {
    if (head === "g") {
      return edit(
        env,
        chat,
        mid,
        "Duración:",
        kb([
          [{ text: "1h", callback_data: "gd:1h" }, { text: "6h", callback_data: "gd:6h" }],
          [{ text: "1d", callback_data: "gd:1d" }, { text: "7d", callback_data: "gd:7d" }],
          [{ text: "30d", callback_data: "gd:30d" }, { text: "♾", callback_data: "gd:0d" }],
          backRow("m")
        ])
      );
    }
    if (head === "gd") {
      const ms = a === "0d" ? 0 : parseDur(a);
      const key = await createKey(env, { dur: ms }, chat);
      return edit(
        env,
        chat,
        mid,
        `✅ <code>${key}</code>\n${ms ? left(Date.now() + ms) : "permanente"}`,
        kb([backRow("g")])
      );
    }
    if (head === "k") return keysList(env, chat, mid, a);
    if (data === "search") {
      await env.KEYS_KV.put(`sess:${chat}`, "search", { expirationTtl: 300 });
      return edit(env, chat, mid, "Manda la key.", kb([backRow("m")]));
    }
    if (data === "stats") return edit(env, chat, mid, await stats(env), kb([backRow("m")]));
    if (data === "f") {
      return edit(
        env,
        chat,
        mid,
        "Gratis manual:",
        kb([
          [{ text: "3h", callback_data: "gf:3" }, { text: "6h", callback_data: "gf:6" }],
          [{ text: "12h", callback_data: "gf:12" }, { text: "24h", callback_data: "gf:24" }],
          backRow("m")
        ])
      );
    }
    if (head === "gf") {
      const h = Number(a);
      const key = await createKey(env, { dur: h * 3600000, hours: h, free: true }, chat);
      return edit(env, chat, mid, `✅ <code>${key}</code>`, kb([backRow("f")]));
    }
    if (data === "master") {
      return edit(
        env,
        chat,
        mid,
        `🛡 <b>Master</b>\n\n<code>${masterOf(env)}</code>\nDispositivo: <code>${(await env.KEYS_KV.get("master:hwid")) || "libre"}</code>`,
        kb([[{ text: "♻️ Liberar dispositivo", callback_data: "mreset" }], backRow("m")])
      );
    }
    if (data === "mreset") {
      await env.KEYS_KV.delete("master:hwid");
      return edit(env, chat, mid, "♻️ Dispositivo liberado.", kb([backRow("master")]));
    }
    if (data === "up") {
      return edit(env, chat, mid, "📦 Manda el archivo .3106 y lo subo con su nombre.", kb([backRow("m")]));
    }
    if (data === "toggle") {
      const s = await state(env);
      s.maintenance = !s.maintenance;
      await env.KEYS_KV.put("state", JSON.stringify(s));
      return menu(env, chat, mid);
    }
    if (data === "rev") return revList(env, chat, mid);
    if (data === "revadd") {
      await env.KEYS_KV.put(`sess:${chat}`, "revadd", { expirationTtl: 300 });
      return edit(
        env,
        chat,
        mid,
        "Manda <code>ID DURACIÓN</code>\nEjemplo: <code>638383883 30d</code>",
        kb([backRow("rev")])
      );
    }
    if (head === "rv") return revDetail(env, chat, mid, a);
    if (head === "rvx") {
      await env.KEYS_KV.delete(`res:${a}`);
      return revList(env, chat, mid);
    }
    if (head === "rvb") {
      const n = await banKeys(env, a);
      return edit(env, chat, mid, `🚫 ${n} keys borradas.`, kb([backRow("rev")]));
    }
    if (data === "promo") return promoPanel(env, chat, mid);
    if (head === "p") {
      const cfg = await promoConfig(env);
      if (a === "on") cfg.on = true;
      if (a === "off") cfg.on = false;
      if (a === "canal") cfg.dest = "canal";
      if (a === "grupo") cfg.dest = "grupo";
      if (a === "ambos") cfg.dest = "ambos";
      if (a === "mas") cfg.hours = Math.min(72, cfg.hours + 1);
      if (a === "menos") cfg.hours = Math.max(1, cfg.hours - 1);
      if (a === "test") {
        await promoSend(env, "PRUEBA · key gratis con anuncio");
        return edit(env, chat, mid, "Enviada.", kb([backRow("promo")]));
      }
      if (a === "add") {
        await env.KEYS_KV.put(`sess:${chat}`, "promo", { expirationTtl: 300 });
        return edit(env, chat, mid, "Manda el texto.", kb([backRow("promo")]));
      }
      if (a === "list") {
        const list = await promoList(env);
        const txt = list.map((t, i) => `${i + 1}. ${t}`).join("\n\n") || "Vacío";
        return edit(env, chat, mid, txt, kb([backRow("promo")]));
      }
      await env.KEYS_KV.put("promo:cfg", JSON.stringify(cfg));
      return promoPanel(env, chat, mid);
    }
  }

  return menu(env, chat, mid);
}

// ---------- texto ----------

async function onText(env, msg) {
  const chat = msg.chat.id;
  const text = (msg.text || "").trim();
  const grupo = msg.chat.type === "group" || msg.chat.type === "supergroup";

  if (grupo) {
    if (text.startsWith("/")) {
      return send(
        env,
        chat,
        "👉 @Brouhsresellers_bot",
        kb([[{ text: "ABRIR BOT", url: `${BOT}?start=gratis` }]])
      );
    }
    return onGroup(env, msg);
  }

  const r = await role(env, chat);

  if (text === "/id") return send(env, chat, `<code>${chat}</code>`);

  if (text.startsWith("/start")) {
    if (text.includes("gratis")) return freeScreen(env, chat, 0);
    return menu(env, chat, 0);
  }
  if (text === "/menu") return menu(env, chat, 0);
  if (text === "/gratis" || text === "/key") return freeScreen(env, chat, 0);

  if (r === "admin" && text === "/diag") {
    return send(
      env,
      chat,
      `kv ${!!env.KEYS_KV}\nmasterTail ${masterOf(env).slice(-4)}\nminVersion ${(await state(env)).minVersion || 0}\ngrupo ${env.GRUPO || "falta"}\nadmin ${adminOf(env)}`
    );
  }

  if (r === "admin" && text === "/masterreset") {
    await env.KEYS_KV.delete("master:hwid");
    return send(env, chat, "♻️ Dispositivo liberado.");
  }

  if (r === "admin" && text.startsWith("/reseller")) {
    const [, id, dur] = text.split(/\s+/);
    const ms = parseDur(dur);
    if (!/^\d+$/.test(id || "") || !ms) {
      return send(env, chat, "Formato: <code>/reseller 638383883 30d</code>");
    }
    await env.KEYS_KV.put(`res:${id}`, JSON.stringify({ exp: Date.now() + ms, by: chat }));
    return send(env, chat, `✅ <code>${id}</code> por ${left(Date.now() + ms)}`);
  }

  if (r === "admin" && text.startsWith("/promo")) {
    const [, sub, ...resto] = text.split(" ");
    const cuerpo = resto.join(" ").trim();
    const cfg = await promoConfig(env);
    if (sub === "on") {
      cfg.on = true;
      await env.KEYS_KV.put("promo:cfg", JSON.stringify(cfg));
      return send(env, chat, "▶️ ON");
    }
    if (sub === "off") {
      cfg.on = false;
      await env.KEYS_KV.put("promo:cfg", JSON.stringify(cfg));
      return send(env, chat, "⏸ OFF");
    }
    if (sub === "cada" && cuerpo) {
      cfg.hours = Math.max(1, parseInt(cuerpo, 10) || 6);
      await env.KEYS_KV.put("promo:cfg", JSON.stringify(cfg));
      return send(env, chat, `Cada ${cfg.hours}h`);
    }
    if (sub === "add" && cuerpo) {
      const list = await promoList(env);
      list.push(cuerpo);
      await env.KEYS_KV.put("promo:list", JSON.stringify(list));
      return send(env, chat, `✅ ${list.length}`);
    }
    if (sub === "list") {
      const list = await promoList(env);
      return send(env, chat, list.map((t, i) => `${i + 1}. ${t}`).join("\n\n") || "Vacío");
    }
    if (sub === "del" && cuerpo) {
      const list = await promoList(env);
      list.splice(parseInt(cuerpo, 10) - 1, 1);
      await env.KEYS_KV.put("promo:list", JSON.stringify(list));
      return send(env, chat, `Quedan ${list.length}`);
    }
    if (sub === "test") {
      await promoSend(env, "PRUEBA · key gratis con anuncio");
      return send(env, chat, "Enviada");
    }
    return send(env, chat, "/promo on|off|cada N|add|list|del|test");
  }

  const sess = await env.KEYS_KV.get(`sess:${chat}`);
  if (sess === "search") {
    await env.KEYS_KV.delete(`sess:${chat}`);
    const k = text.toUpperCase();
    if (!(await readKey(env, k))) return send(env, chat, "No existe.", kb([backRow("m")]));
    return keyDetail(env, chat, 0, k, "m");
  }
  if (sess === "revadd") {
    await env.KEYS_KV.delete(`sess:${chat}`);
    const [id, dur] = text.split(/\s+/);
    const ms = parseDur(dur);
    if (!/^\d+$/.test(id || "") || !ms) return send(env, chat, "Formato: <code>638383883 30d</code>");
    await env.KEYS_KV.put(`res:${id}`, JSON.stringify({ exp: Date.now() + ms, by: chat }));
    return send(env, chat, `✅ <code>${id}</code> por ${left(Date.now() + ms)}`);
  }
  if (sess === "promo") {
    await env.KEYS_KV.delete(`sess:${chat}`);
    const list = await promoList(env);
    list.push(text);
    await env.KEYS_KV.put("promo:list", JSON.stringify(list));
    return send(env, chat, `✅ ${list.length}`);
  }

  return send(env, chat, "Usa /start.", kb([contactRow()]));
}

// ---------- app ----------

async function validate(env, body) {
  const key = (body.key || "").trim().toUpperCase();
  const hwid = (body.hwid || "").trim();
  if (!hwid) return json({ ok: false, reason: "unknown" }, 401);

  const kind = kindOf(env, key);
  if (!kind) return json({ ok: false, reason: "unknown" }, 401);

  if (kind === "master") {
    const bound = await masterBind(env, hwid);
    if (!bound.ok) return json({ ok: false, reason: bound.reason }, 401);
    return json({ ok: true, expiresAt: 0, permanent: true });
  }

  const info = await readKey(env, key);
  if (!info) return json({ ok: false, reason: "unknown" }, 401);
  if (info.exp && info.exp < Date.now()) return json({ ok: false, reason: "expired" }, 401);
  return json({ ok: true, expiresAt: info.exp || 0 });
}

async function session(env, body) {
  const key = (body.key || "").trim().toUpperCase();
  const hwid = (body.hwid || "").trim();
  if (!hwid) return json({ ok: false, reason: "unknown" }, 401);

  if (!(await versionOk(env, body.version))) {
    const s = await state(env);
    return json({ ok: false, reason: "update", minVersion: s.minVersion || 0 }, 426);
  }

  const kind = kindOf(env, key);
  if (!kind) return json({ ok: false, reason: "unknown" }, 401);

  if (kind === "master") {
    const bound = await masterBind(env, hwid);
    if (!bound.ok) return json({ ok: false, reason: bound.reason }, 401);
  } else {
    const info = await readKey(env, key);
    if (!info) return json({ ok: false, reason: "unknown" }, 401);
    if (info.exp && info.exp < Date.now()) return json({ ok: false, reason: "expired" }, 401);
  }

  const token = block(24).toLowerCase() + block(24).toLowerCase();
  await env.KEYS_KV.put(`tok:${token}`, JSON.stringify({ hwid, key }), { expirationTtl: 86400 });
  return json({ ok: true, token });
}

async function tokenOk(env, request, hwid) {
  const token = request.headers.get("t") || "";
  if (!token) return false;
  const raw = await env.KEYS_KV.get(`tok:${token}`);
  if (!raw) return false;
  try {
    return JSON.parse(raw).hwid === hwid;
  } catch {
    return false;
  }
}

export default {
  async scheduled(event, env, ctx) {
    ctx.waitUntil(promoRun(env));
  },

  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname;

    if (request.method === "OPTIONS") {
      return new Response(null, {
        headers: {
          "access-control-allow-origin": "*",
          "access-control-allow-headers": "content-type,t,h,x-app",
          "access-control-allow-methods": "GET,POST"
        }
      });
    }

    if (path === "/health") return json({ ok: true });

    if (path === "/diag") {
      let kv = false;
      let probe = "";
      try {
        await env.KEYS_KV.put("probe", "1");
        kv = (await env.KEYS_KV.get("probe")) === "1";
        await env.KEYS_KV.delete("probe");
      } catch (e) {
        probe = String(e);
      }
      return json({
        kv,
        probe,
        token: !!env.BOT_TOKEN,
        masterTail: masterOf(env).slice(-4),
        minVersion: (await state(env)).minVersion || 0,
        grupo: env.GRUPO || null,
        admin: adminOf(env)
      });
    }

    if (path === "/state") {
      const s = await state(env);
      return json({ maintenance: s.maintenance, message: s.message, minVersion: s.minVersion || 0 });
    }

    if (path === "/validate" && request.method === "POST") {
      if ((request.headers.get("x-app") || "") !== APP_SECRET) return json({ ok: false, reason: "app" }, 401);
      return validate(env, await request.json().catch(() => ({})));
    }

    if (path === "/session" && request.method === "POST") {
      if ((request.headers.get("x-app") || "") !== APP_SECRET) return json({ ok: false, reason: "app" }, 401);
      return session(env, await request.json().catch(() => ({})));
    }

    if (path === "/catalog") {
      const list = await env.PACKS_KV.list({ limit: 1000 });
      return json({ ok: true, packs: list.keys.map((k) => k.name) });
    }

    if (path.startsWith("/pkg/")) {
      const name = path.slice(5);
      const h = request.headers.get("h") || "";
      if (!h) return json({ ok: false, reason: "hwid" }, 401);
      if (!(await tokenOk(env, request, h))) return json({ ok: false, reason: "token" }, 401);
      const buf = await env.PACKS_KV.get(name, "arrayBuffer");
      if (!buf) return json({ ok: false, reason: "missing" }, 404);
      return new Response(buf, {
        headers: { "content-type": "application/octet-stream", "cache-control": "private, max-age=86400" }
      });
    }

    if (path === "/pass/redeem") {
      const pass = (url.searchParams.get("p") || "").toLowerCase();
      if (!pass) return json({ ok: false, reason: "pass" }, 400);
      const raw = await env.KEYS_KV.get(`pass:${pass}`);
      if (!raw) return adPage("Pase inválido o ya usado.", 0, pass);
      let info = {};
      try {
        info = JSON.parse(raw);
      } catch {}
      return adPage(null, ADS[info.hours] || 2, pass);
    }

    if (path === "/pass/claim") {
      const pass = (url.searchParams.get("p") || "").toLowerCase();
      if (!pass) return json({ ok: false, reason: "pass" }, 400);
      const out = await redeemPass(env, pass);
      return json(out, out.ok ? 200 : 400);
    }

    if (path === "/admin/master-reset") {
      if ((request.headers.get("x-gate") || "") !== (env.GATE_SECRET || "veeex-gate-2026-lyvstoremx-9f3a")) {
        return json({ ok: false }, 401);
      }
      await env.KEYS_KV.delete("master:hwid");
      return json({ ok: true });
    }

    if (path === "/tg" && request.method === "POST") {
      const secret = request.headers.get("x-telegram-bot-api-secret-token") || "";
      if (secret !== (env.WEBHOOK_SECRET || "")) return json({ ok: false }, 401);
      const update = await request.json().catch(() => ({}));
      if (update.callback_query) await onCallback(env, update.callback_query);
      else if (update.message?.new_chat_members) await onJoin(env, update.message);
      else if (update.message) await onText(env, update.message);
      return json({ ok: true });
    }

    return json({ ok: false, reason: "route" }, 404);
  }
};
