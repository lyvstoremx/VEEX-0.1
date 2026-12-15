// VEEX gate — sesión, keys, bot y parches

const APP_SECRET = "VEEX-APP-K3X9";
const GATE_FALLBACK = "veeex-gate-2026-lyvstoremx-9f3a";
const TTL = 60 * 60 * 24;
const MASTER = "LEVI-9F4K-2XQ7-R3MZ";
const ADMIN_ID = "8426713423";
const CONTACT = "https://t.me/levibrouh";
const CANAL = "@levibrouhs";
const BOT = "https://t.me/Brouhsresellers_bot";
const TOKEN_FALLBACK = "9265451183:AAGkhPWPfqZRDg1lEx6a5qiOXk1XCEaaNhM";
const HOOK_FALLBACK = "veexwh8k2m";

const PACKS = [
  "aim_head", "aim_drag", "aim_cuello", "aim_pecho",
  "aim_head_antena", "aim_drag_antena", "aim_cuello_antena", "aim_pecho_antena",
  "holo_armas_verde", "holo_armas_amarillo", "holo_armas_azul", "holo_armas_rosa",
  "holo_armas_negro", "holo_armas_robo_rojo", "holo_armas_robo_azul",
  "holo_armas_x_cian", "holo_armas_x_rosamorado",
  "holo_pj_verde", "holo_pj_amarillo", "holo_pj_azul", "holo_pj_rosa",
  "holo_pj_negro", "holo_pj_robo_rojo", "holo_pj_robo_azul",
  "holo_pj_x_cian", "holo_pj_x_rosamorado"
];

const HOURS = { 3: 6, 6: 12, 12: 24 };

const enc = new TextEncoder();
const masterOf = (env) => (env.MASTER || MASTER).trim().toUpperCase();

function b64url(bytes) {
  let s = "";
  for (const b of new Uint8Array(bytes)) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function unb64url(str) {
  const s = str.replace(/-/g, "+").replace(/_/g, "/");
  const pad = s + "=".repeat((4 - (s.length % 4)) % 4);
  return Uint8Array.from(atob(pad), (c) => c.charCodeAt(0));
}

async function hmacKey(env) {
  const secret = env.GATE_SECRET || GATE_FALLBACK;
  return crypto.subtle.importKey(
    "raw", enc.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign", "verify"]
  );
}

async function sign(env, payload) {
  const data = enc.encode(JSON.stringify(payload));
  const sig = await crypto.subtle.sign("HMAC", await hmacKey(env), data);
  return `${b64url(data)}.${b64url(sig)}`;
}

async function verify(env, token) {
  if (!token || !token.includes(".")) return null;
  const [body, sig] = token.split(".");
  try {
    const ok = await crypto.subtle.verify("HMAC", await hmacKey(env), unb64url(sig), unb64url(body));
    if (!ok) return null;
    const payload = JSON.parse(new TextDecoder().decode(unb64url(body)));
    if (!payload.exp || payload.exp < Math.floor(Date.now() / 1000)) return null;
    return payload;
  } catch {
    return null;
  }
}

const json = (data, status = 200) =>
  new Response(JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" }
  });

const PAID = /^VEEX(?:-[A-Z0-9]{4}){5}$/;
const FREE = /^VEEX-FREE-\d{1,2}HRS-[A-Z0-9]{4}-[A-Z0-9]{4}$/;

function kindOf(key, env) {
  const v = (key || "").trim().toUpperCase();
  if (v === masterOf(env)) return "master";
  if (FREE.test(v)) return "free";
  if (PAID.test(v)) return "paid";
  return null;
}

function allows(name) {
  return PACKS.includes(name);
}

function adminOk(url, env) {
  const given = url.searchParams.get("s") || "";
  const secret = env.ADMIN || masterOf(env);
  if (!given || !secret || given.length !== secret.length) return false;
  let diff = 0;
  for (let i = 0; i < secret.length; i++) diff |= given.charCodeAt(i) ^ secret.charCodeAt(i);
  return diff === 0;
}

async function versionOk(request, env) {
  const s = await state(env);
  const minV = s.minVersion || 0;
  if (!minV) return true;
  return Number(request.headers.get("x-app-version") || 0) >= minV;
}

// ---------- keys ----------

const CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";

function block(n) {
  const b = new Uint8Array(n);
  crypto.getRandomValues(b);
  let s = "";
  for (const x of b) s += CHARS[x % CHARS.length];
  return s;
}

function paidKey() {
  return "VEEX-" + [0, 1, 2, 3, 4].map(() => block(4)).join("-");
}

function freeKey(hours) {
  return `VEEX-FREE-${hours}HRS-${block(4)}-${block(4)}`;
}

async function createKey(env, exp, multi, by, free, hours) {
  let key = free ? freeKey(hours) : paidKey();
  for (let i = 0; i < 6; i++) {
    if (!(await env.KEYS_KV.get(key))) break;
    key = free ? freeKey(hours) : paidKey();
  }
  await env.KEYS_KV.put(
    key,
    JSON.stringify({ exp, hwid: "", multi, free, hours: hours || 0, by, at: Date.now() })
  );
  return key;
}

async function readKey(env, key) {
  const raw = await env.KEYS_KV.get(key);
  if (!raw) return null;
  try { return JSON.parse(raw); } catch { return null; }
}

function left(exp) {
  if (!exp) return "permanente";
  const s = exp - Date.now();
  if (s <= 0) return "vencida";
  const h = Math.floor(s / 3600000);
  const m = Math.floor((s % 3600000) / 60000);
  if (h > 0) return `${h}h ${m}m`;
  return `${m}m`;
}

// ---------- master ----------

async function masterState(env) {
  const raw = await env.KEYS_KV.get("master:hwid");
  if (!raw) return null;
  try { return JSON.parse(raw); } catch { return null; }
}

async function masterBind(env, hwid) {
  const st = await masterState(env);
  if (!st) {
    await env.KEYS_KV.put("master:hwid", JSON.stringify({ hwid, at: Date.now() }));
    return { ok: true };
  }
  if (st.hwid === hwid) return { ok: true };
  return { ok: false, reason: "device_mismatch" };
}

// ---------- telegram ----------

const api = (env, method) => `https://api.telegram.org/bot${env.BOT_TOKEN || TOKEN_FALLBACK}/${method}`;

async function tg(env, method, payload) {
  const res = await fetch(api(env, method), {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(payload)
  });
  return res.json().catch(() => ({}));
}

const send = (env, chat, text, kb) =>
  tg(env, "sendMessage", { chat_id: chat, text, parse_mode: "HTML", reply_markup: kb, disable_web_page_preview: true });

const edit = (env, chat, mid, text, kb) =>
  tg(env, "editMessageText", { chat_id: chat, message_id: mid, text, parse_mode: "HTML", reply_markup: kb, disable_web_page_preview: true });

const answer = (env, id, text) => tg(env, "answerCallbackQuery", { callback_query_id: id, text });

const kb = (rows) => ({ inline_keyboard: rows });
const backRow = (t) => [{ text: "◀️ Volver", callback_data: t }];

function contactRow() {
  return [{ text: "📞 Contacto", url: CONTACT }];
}

async function inChat(env, chat, id) {
  if (!chat) return false;
  const r = await tg(env, "getChatMember", { chat_id: chat, user_id: id });
  const st = r && r.result && r.result.status;
  return st === "creator" || st === "administrator" || st === "member";
}

// ---------- acceso ----------

async function role(env, id) {
  if (String(id) === (env.ADMIN_ID || ADMIN_ID)) return "admin";
  const raw = await env.KEYS_KV.get(`res:${id}`);
  if (raw) {
    try {
      const info = JSON.parse(raw);
      if (!info.exp || info.exp > Date.now()) return "reseller";
    } catch {}
  }
  return "user";
}

async function state(env) {
  const raw = await env.KEYS_KV.get("state");
  if (!raw) return { maintenance: false, message: "", minVersion: 0 };
  try { return { maintenance: false, message: "", minVersion: 0, ...JSON.parse(raw) }; }
  catch { return { maintenance: false, message: "", minVersion: 0 }; }
}

// ---------- menús ----------

const WELCOME = `VEEX · EXTERNAL

🎬 <b>Key gratis</b>: mira anuncios y entras 3, 6 o 12 horas.
💳 <b>Sin anuncios</b>: compra y olvídate.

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
    [{ text: "🆓 Gratis manual", callback_data: "f" }, { text: "📊 Stats", callback_data: "stats" }],
    [{ text: "📣 Promos", callback_data: "promo" }, { text: "🛡 Master", callback_data: "master" }],
    [{ text: "📦 Subir parche", callback_data: "up" }],
    contactRow()
  ]);
}

async function menu(env, chat, mid) {
  const r = await role(env, chat);
  if (r === "admin") {
    const keyboard = adminKb();
    return mid ? edit(env, chat, mid, "VEEX · ADMIN", keyboard) : send(env, chat, "VEEX · ADMIN", keyboard);
  }
  return mid ? edit(env, chat, mid, WELCOME, publicKb()) : send(env, chat, WELCOME, publicKb());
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
    const rows = [];
    if (!okCanal) rows.push([{ text: "📢 CANAL", url: "https://t.me/levibrouhs" }]);
    if (!okGrupo && env.GRUPO) rows.push([{ text: "💬 GRUPO", url: "https://t.me/brouhscheat" }]);
    rows.push([{ text: "✅ YA ESTOY", callback_data: "gratis" }]);
    rows.push(backRow("m"));
    return edit(env, chat, mid,
      `Para la key gratis necesitas estar en ${faltan.join(" y ")}.\n\nEntra y vuelve a intentar.`,
      kb(rows));
  }

  const cd = Number((await env.KEYS_KV.get(`cd:${id}`)) || 0);
  if (cd > Date.now()) {
    const min = Math.ceil((cd - Date.now()) / 60000);
    return edit(env, chat, mid,
      `Ya reclamaste.\nVuelve en <b>${Math.floor(min / 60)}h ${min % 60}m</b>.`,
      kb([backRow("m")]));
  }

  return edit(env, chat, mid,
    "Elige cuánto quieres:\n\n3h · 2 anuncios\n6h · 5 anuncios\n12h · 10 anuncios",
    kb([
      [{ text: "3 HORAS", callback_data: "ga:3" }],
      [{ text: "6 HORAS", callback_data: "ga:6" }],
      [{ text: "12 HORAS", callback_data: "ga:12" }],
      backRow("m")
    ]));
}

async function issuePass(env, id, hours) {
  const pass = block(20).toLowerCase();
  await env.KEYS_KV.put(`pass:${pass}`, JSON.stringify({ id, hours, exp: Date.now() + 900000 }));
  return pass;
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
  const link = msg.entities?.some((e) => e.type === "url" || e.type === "text_link")
    || /(https?:\/\/|www\.|t\.me\/|@[a-zA-Z0-9_]{4,})/i.test(text);
  if (!link) return;

  await tg(env, "deleteMessage", { chat_id: chat, message_id: msg.message_id });

  const key = `warn:${chat}:${user.id}`;
  const n = Number((await env.KEYS_KV.get(key)) || 0) + 1;
  const men = `<a href="tg://user?id=${user.id}">${user.first_name}</a>`;

  if (n <= 3) {
    await env.KEYS_KV.put(key, String(n), { expirationTtl: 86400 });
    const aviso = n === 3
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
    const r = await send(env, chat,
      `👋 ${men}\n\nKey gratis: /gratis\nComprar: ${CONTACT}`,
      kb([[{ text: "🆓 KEY GRATIS", url: `${BOT}?start=gratis` }]]));
    const mid = r?.result?.message_id;
    if (mid) setTimeout(() => tg(env, "deleteMessage", { chat_id: chat, message_id: mid }), 20000);
  }
}

// ---------- promos ----------

async function promoConfig(env) {
  const raw = await env.KEYS_KV.get("promo:cfg");
  const base = { on: true, hours: 6 };
  if (!raw) return base;
  try { return { ...base, ...JSON.parse(raw) }; } catch { return base; }
}

async function promoList(env) {
  const raw = await env.KEYS_KV.get("promo:list");
  if (!raw) return [];
  try { return JSON.parse(raw); } catch { return []; }
}

async function promoSend(env, text) {
  await send(env, env.CANAL || CANAL, text, kb([
    [{ text: "🆓 KEY GRATIS", url: `${BOT}?start=gratis` }],
    [{ text: "💳 COMPRAR", url: CONTACT }]
  ]));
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

// ---------- handlers ----------

async function onCallback(env, cq) {
  const chat = cq.message.chat.id;
  const mid = cq.message.message_id;
  const data = cq.data;
  const r = await role(env, chat);
  const [head, a] = data.split(":");
  await answer(env, cq.id);

  if (data === "m") return menu(env, chat, mid);
  if (data === "gratis") return freeScreen(env, chat, mid);

  if (head === "ga") {
    const hours = parseInt(a, 10);
    if (!HOURS[hours]) return freeScreen(env, chat, mid);
    const pass = await issuePass(env, chat, hours);
    return edit(env, chat, mid,
      `Pase listo para <b>${hours}h</b>.\nAbre la app y mira los anuncios.`,
      kb([
        [{ text: "▶️ ABRIR VEEX", url: `veeex://ad/${pass}` }],
        [{ text: "📋 COPIAR PASE", callback_data: `pc:${pass}` }],
        backRow("m")
      ]));
  }

  if (head === "pc") {
    await send(env, chat, `<code>${data.slice(3)}</code>`);
    return;
  }

  if (head === "g") {
    if (r !== "admin") return;
    if (!a) {
      return edit(env, chat, mid, "Duración:", kb([
        [{ text: "1d", callback_data: "g:1" }, { text: "7d", callback_data: "g:7" }],
        [{ text: "30d", callback_data: "g:30" }, { text: "∞", callback_data: "g:0" }],
        backRow("m")
      ]));
    }
    const days = parseInt(a, 10);
    const exp = days === 0 ? 0 : Date.now() + days * 86400000;
    const key = await createKey(env, exp, false, chat, false, 0);
    return edit(env, chat, mid, `✅ <code>${key}</code>\n${days === 0 ? "permanente" : days + "d"}`, kb([
      [{ text: "📋 Keys", callback_data: "k:0" }], backRow("m")
    ]));
  }

  if (head === "f") {
    if (r !== "admin") return;
    const key = await createKey(env, Date.now() + 10800000, true, chat, true, 3);
    return edit(env, chat, mid, `🆓 <code>${key}</code>`, kb([[{ text: "📋 Keys", callback_data: "k:0" }], backRow("m")]));
  }

  if (head === "k") {
    if (r !== "admin") return;
    const list = await env.KEYS_KV.list({ limit: 200, prefix: "VEEX-" });
    if (!list.keys.length) return edit(env, chat, mid, "Sin keys.", kb([backRow("m")]));
    const pages = Math.ceil(list.keys.length / 8);
    const page = Math.min(Math.max(0, parseInt(a || "0", 10)), pages - 1);
    const rows = list.keys.slice(page * 8, page * 8 + 8).map((k) => [{ text: k.name, callback_data: `d:${k.name}` }]);
    rows.push([{ text: `${page + 1}/${pages}`, callback_data: `k:${page}` }]);
    rows.push(backRow("m"));
    return edit(env, chat, mid, `Keys: ${list.keys.length}`, kb(rows));
  }

  if (head === "d") {
    const key = data.slice(2);
    const info = await readKey(env, key);
    if (!info) return edit(env, chat, mid, "No existe.", kb([backRow("k:0")]));
    return edit(env, chat, mid,
      `<code>${key}</code>\nRestante: ${left(info.exp)}\nDispositivo: ${info.hwid ? "atado" : "libre"}`,
      kb([[{ text: "🗑 Eliminar", callback_data: `x:${key}` }], backRow("k:0")]));
  }

  if (head === "x") {
    await env.KEYS_KV.delete(data.slice(2));
    return edit(env, chat, mid, "🗑 Eliminada", kb([backRow("k:0")]));
  }

  if (data === "stats") {
    if (r !== "admin") return;
    const list = await env.KEYS_KV.list({ limit: 1000, prefix: "VEEX-" });
    let alive = 0, free = 0;
    for (const e of list.keys) {
      const info = await readKey(env, e.name);
      if (!info) continue;
      if (!info.exp || info.exp > Date.now()) alive++;
      if (info.free) free++;
    }
    return edit(env, chat, mid, `Total: ${list.keys.length}\nActivas: ${alive}\nGratis: ${free}`, kb([backRow("m")]));
  }

  if (data === "promo") {
    if (r !== "admin") return;
    const cfg = await promoConfig(env);
    const list = await promoList(env);
    return edit(env, chat, mid,
      `Promos: ${cfg.on ? "ON" : "OFF"} · cada ${cfg.hours}h · ${list.length} mensajes`,
      kb([
        [{ text: cfg.on ? "⏸ Apagar" : "▶️ Encender", callback_data: "po" }],
        [{ text: "🧪 Probar", callback_data: "pt" }],
        backRow("m")
      ]));
  }

  if (data === "po") {
    if (r !== "admin") return;
    const cfg = await promoConfig(env);
    cfg.on = !cfg.on;
    await env.KEYS_KV.put("promo:cfg", JSON.stringify(cfg));
    return edit(env, chat, mid,
      `Promos: ${cfg.on ? "ON" : "OFF"}`,
      kb([[{ text: cfg.on ? "⏸ Apagar" : "▶️ Encender", callback_data: "po" }], backRow("m")]));
  }

  if (data === "pt") {
    if (r !== "admin") return;
    await promoSend(env, "VEEX activo · 3 horas gratis\nMira un anuncio y entra.");
    return;
  }

  if (data === "master") {
    if (r !== "admin") return;
    const st = await masterState(env);
    return edit(env, chat, mid,
      `🛡 <code>${masterOf(env)}</code>\n${st ? "Atada a un dispositivo" : "Libre"}`,
      kb([...(st ? [[{ text: "♻️ Reset", callback_data: "mres" }]] : []), backRow("m")]));
  }

  if (data === "mres") {
    if (r !== "admin") return;
    await env.KEYS_KV.delete("master:hwid");
    return edit(env, chat, mid, "🛡 Reset hecho", kb([backRow("m")]));
  }

  if (data === "up") {
    if (r !== "admin") return;
    return edit(env, chat, mid, "Manda el <code>.3106</code> como documento.", kb([backRow("m")]));
  }
}

async function onDocument(env, msg) {
  const chat = msg.chat.id;
  if ((await role(env, chat)) !== "admin") return;
  const name = (msg.document?.file_name || "").toLowerCase().replace(/\.3106$/, "").replace(/[^a-z0-9_]/g, "");
  if (!name) return send(env, chat, "Nombre inválido.", kb([backRow("m")]));
  const info = await tg(env, "getFile", { file_id: msg.document.file_id });
  const path = info?.result?.file_path;
  if (!path) return send(env, chat, "No pude bajarlo.", kb([backRow("m")]));
  const res = await fetch(`https://api.telegram.org/file/bot${env.BOT_TOKEN || TOKEN_FALLBACK}/${path}`);
  if (!res.ok) return send(env, chat, "Falló la descarga.", kb([backRow("m")]));
  const buf = await res.arrayBuffer();
  await env.PACKS_KV.put(name, buf);
  return send(env, chat, `✅ <code>${name}</code>`, kb([backRow("m")]));
}

async function onText(env, msg) {
  const chat = msg.chat.id;
  const text = (msg.text || "").trim();
  const grupo = msg.chat.type === "group" || msg.chat.type === "supergroup";
  if (grupo) return onGroup(env, msg);

  const r = await role(env, chat);

  if (text.startsWith("/start")) {
    if (text.includes("gratis")) return freeScreen(env, chat, 0);
    return menu(env, chat, 0);
  }
  if (text === "/menu") return menu(env, chat, 0);
  if (text === "/gratis") return freeScreen(env, chat, 0);

  if (r === "admin" && text.startsWith("/promo")) {
    const [, sub, ...resto] = text.split(" ");
    const cuerpo = resto.join(" ").trim();
    const cfg = await promoConfig(env);
    if (sub === "on") { cfg.on = true; await env.KEYS_KV.put("promo:cfg", JSON.stringify(cfg)); return send(env, chat, "✅ ON"); }
    if (sub === "off") { cfg.on = false; await env.KEYS_KV.put("promo:cfg", JSON.stringify(cfg)); return send(env, chat, "⏸ OFF"); }
    if (sub === "cada" && cuerpo) { cfg.hours = Math.max(1, parseInt(cuerpo, 10)); await env.KEYS_KV.put("promo:cfg", JSON.stringify(cfg)); return send(env, chat, `Cada ${cfg.hours}h`); }
    if (sub === "add" && cuerpo) { const l = await promoList(env); l.push(cuerpo); await env.KEYS_KV.put("promo:list", JSON.stringify(l)); return send(env, chat, `✅ ${l.length}`); }
    if (sub === "list") { const l = await promoList(env); return send(env, chat, l.map((t, i) => `${i + 1}. ${t}`).join("\n\n") || "Vacío"); }
    if (sub === "del" && cuerpo) { const l = await promoList(env); l.splice(parseInt(cuerpo, 10) - 1, 1); await env.KEYS_KV.put("promo:list", JSON.stringify(l)); return send(env, chat, `Quedan ${l.length}`); }
    if (sub === "test") { await promoSend(env, "PRUEBA · key gratis con anuncio"); return send(env, chat, "Enviada"); }
    return send(env, chat, "/promo on|off|cada N|add|list|del|test");
  }

  return send(env, chat, "Usa /start.", kb([contactRow()]));
}

// ---------- app ----------

async function validate(env, body) {
  const key = (body.key || "").trim().toUpperCase();
  const hwid = (body.hwid || "").trim();
  if (!hwid) return json({ ok: false, reason: "unknown" }, 401);

  const kind = kindOf(key, env);
  if (!kind) return json({ ok: false, reason: "unknown" }, 401);

  if (kind === "master") {
    const bound = await masterBind(env, hwid);
    if (!bound.ok) return json({ ok: false, reason: bound.reason }, 401);
    return json({ ok: true, expiresAt: 0, permanent: true });
  }

  const info = await readKey(env, key);
  if (!info) return json({ ok: false, reason: "unknown" }, 401);
  if (info.exp && info.exp < Date.now()) return json({ ok: false, reason: "expired" }, 401);
  if (!info.multi) {
    if (info.hwid && info.hwid !== hwid) return json({ ok: false, reason: "device_mismatch" }, 401);
    if (!info.hwid) {
      info.hwid = hwid;
      await env.KEYS_KV.put(key, JSON.stringify(info));
    }
  }
  return json({ ok: true, expiresAt: info.exp || 0, permanent: !info.exp });
}

export default {
  async scheduled(event, env, ctx) {
    ctx.waitUntil(promoRun(env));
  },

  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname;

    if (path === "/health") return json({ ok: true });

    if (path === "/diag") {
      return json({
        kv: !!env.KEYS_KV,
        token: !!env.BOT_TOKEN,
        masterTail: masterOf(env).slice(-4),
        minVersion: (await state(env)).minVersion || 0
      });
    }

    if (path === "/state") {
      const s = await state(env);
      return json({ maintenance: s.maintenance, message: s.message, minVersion: s.minVersion || 0 });
    }

    if (path === "/validate" && request.method === "POST") {
      if ((request.headers.get("x-app-secret") || "") !== APP_SECRET) return json({ ok: false, reason: "unauthorized" }, 401);
      if (!(await versionOk(request, env))) return json({ ok: false, reason: "outdated" }, 401);
      let body = {};
      try { body = await request.json(); } catch { return json({ ok: false, reason: "body" }, 400); }
      return validate(env, body);
    }

    if (path === "/tg" && request.method === "POST") {
      const hook = env.WEBHOOK_SECRET || HOOK_FALLBACK;
      if (request.headers.get("x-telegram-bot-api-secret-token") !== hook) return json({ ok: false }, 401);
      let update = {};
      try { update = await request.json(); } catch { return json({ ok: true }); }
      try {
        if (update.callback_query) await onCallback(env, update.callback_query);
        else if (update.message?.new_chat_members) await onJoin(env, update.message);
        else if (update.message?.document) await onDocument(env, update.message);
        else if (update.message) await onText(env, update.message);
      } catch (e) {
        return json({ ok: false, err: String(e) }, 500);
      }
      return json({ ok: true });
    }

    if (path === "/pass/redeem" && request.method === "POST") {
      let body = {};
      try { body = await request.json(); } catch { return json({ ok: false, reason: "body" }, 400); }
      const raw = await env.KEYS_KV.get(`pass:${body.pass}`);
      if (!raw) return json({ ok: false, reason: "pass" }, 401);
      const pass = JSON.parse(raw);
      if (pass.exp < Date.now()) return json({ ok: false, reason: "pass_expired" }, 401);
      if (!HOURS[pass.hours]) return json({ ok: false, reason: "pass" }, 400);

      const key = await createKey(env, Date.now() + pass.hours * 3600000, false, pass.id, true, pass.hours);
      await env.KEYS_KV.delete(`pass:${body.pass}`);
      await env.KEYS_KV.put(`cd:${pass.id}`, String(Date.now() + HOURS[pass.hours] * 3600000));
      return json({ ok: true, key, hours: pass.hours });
    }

    if (path === "/admin/master-reset") {
      if (!adminOk(url, env)) return json({ ok: false }, 401);
      await env.KEYS_KV.delete("master:hwid");
      return json({ ok: true });
    }

    if (path === "/catalog") {
      const payload = await verify(env, url.searchParams.get("t"));
      if (!payload) return json({ ok: false, reason: "session" }, 401);
      return json({ ok: true, packages: PACKS });
    }

    if (path === "/session" && request.method === "POST") {
      if (!(await versionOk(request, env))) return json({ ok: false, reason: "outdated" }, 401);
      let body = {};
      try { body = await request.json(); } catch { return json({ ok: false, reason: "body" }, 400); }

      const key = (body.key || "").trim().toUpperCase();
      const hwid = (body.hwid || "").trim();
      if (!hwid) return json({ ok: false, reason: "hwid" }, 400);

      const kind = kindOf(key, env);
      if (!kind) return json({ ok: false, reason: "unknown" }, 401);

      if (kind === "master") {
        const bound = await masterBind(env, hwid);
        if (!bound.ok) return json({ ok: false, reason: bound.reason }, 401);
      } else {
        const out = await validate(env, { key, hwid });
        const data = await out.json();
        if (!data.ok) return json({ ok: false, reason: data.reason }, 401);
      }

      const exp = Math.floor(Date.now() / 1000) + TTL;
      return json({ ok: true, token: await sign(env, { hwid, exp }), tier: kind, exp });
    }

    if (path.startsWith("/pkg/")) {
      const name = path.slice(5).replace(/\.3106$/, "");
      if (!/^[a-z0-9_]+$/.test(name)) return json({ ok: false, reason: "name" }, 400);
      const payload = await verify(env, url.searchParams.get("t"));
      if (!payload) return json({ ok: false, reason: "session" }, 401);
      const hwid = url.searchParams.get("h");
      if (!hwid || hwid !== payload.hwid) return json({ ok: false, reason: "device" }, 403);
      if (!allows(name)) return json({ ok: false, reason: "plan" }, 403);
      const buf = await env.PACKS_KV.get(name, "arrayBuffer");
      if (!buf) return json({ ok: false, reason: "missing" }, 404);
      return new Response(buf, { headers: { "content-type": "application/octet-stream", "cache-control": "private, max-age=86400" } });
    }

    return json({ ok: false, reason: "route" }, 404);
  }
};
