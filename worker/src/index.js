// VEEX gate — sesión, keys, bot de admin y entrega de parches

const APP_SECRET = "VEEX-APP-K3X9";
const GATE_FALLBACK = "veeex-gate-2026-lyvstoremx-9f3a";
const TTL = 60 * 60 * 24;
const MASTER = "LEVI-9F4K-2XQ7-R3MZ";
const ADMIN_ID = "8426713423";
const CONTACT = "https://t.me/levibrouh";
const TOKEN_FALLBACK = "9265451183:AAGkhPWPfqZRDg1lEx6a5qiOXk1XCEaaNhM";
const HOOK_FALLBACK = "veexwh8k2m";

const AIMS = [
  "aim_head", "aim_drag", "aim_cuello", "aim_pecho",
  "aim_head_antena", "aim_drag_antena", "aim_cuello_antena", "aim_pecho_antena"
];

const FREE_PACKS = ["aim_head", "holo_armas_verde", "holo_pj_verde"];
const BASIC_PACKS = [
  "aim_head", "aim_pecho", "aim_head_antena", "aim_pecho_antena",
  "holo_armas_amarillo", "holo_armas_azul", "holo_armas_rosa",
  "holo_pj_amarillo", "holo_pj_azul", "holo_pj_rosa"
];
const PREMIUM_EXTRA = [
  ...AIMS,
  "holo_armas_negro", "holo_armas_robo_rojo", "holo_armas_robo_azul",
  "holo_armas_x_cian", "holo_armas_x_rosamorado",
  "holo_pj_negro", "holo_pj_robo_rojo", "holo_pj_robo_azul",
  "holo_pj_x_cian", "holo_pj_x_rosamorado"
];
const PACKS = {
  free: FREE_PACKS,
  basic: [...new Set([...FREE_PACKS, ...BASIC_PACKS])],
  premium: [...new Set([...FREE_PACKS, ...BASIC_PACKS, ...PREMIUM_EXTRA])]
};

const ALL = [...new Set(Object.values(PACKS).flat())];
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

function tierOf(k, env) {
  const v = (k || "").trim().toUpperCase();
  if (v === masterOf(env)) return "master";
  if (v.startsWith("VEEX-BASIC-")) return "basic";
  if (v.startsWith("VEEX-PREMIUM-")) return "premium";
  return null;
}

function allows(tier, name) {
  if (tier === "master") return true;
  return (PACKS[tier] || []).includes(name);
}

function adminOk(url, env) {
  const given = url.searchParams.get("s") || "";
  const secret = env.ADMIN || masterOf(env);
  if (!given || !secret || given.length !== secret.length) return false;
  let diff = 0;
  for (let i = 0; i < secret.length; i++) diff |= given.charCodeAt(i) ^ secret.charCodeAt(i);
  return diff === 0;
}

async function store(env, name) {
  return (await env.PACKS_KV.get(name, "arrayBuffer")) || null;
}

async function versionOk(request, env) {
  const s = await state(env);
  const minV = s.minVersion || 0;
  if (!minV) return true;
  const ver = Number(request.headers.get("x-app-version") || 0);
  return ver >= minV;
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

function newKey(tier) {
  return tier === "basic"
    ? `VEEX-BASIC-${block(4)}-${block(4)}_${block(4)}`
    : `VEEX-PREMIUM-${block(4)}-${block(4)}-${block(4)}`;
}

async function createKey(env, tier, exp, multi, by, free = false) {
  let key = newKey(tier);
  for (let i = 0; i < 5; i++) {
    if (!(await env.KEYS_KV.get(key))) break;
    key = newKey(tier);
  }
  await env.KEYS_KV.put(
    key,
    JSON.stringify({ tier, exp, hwid: "", multi, free, by, at: Date.now() })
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
  const d = Math.floor(s / 86400000);
  const h = Math.floor((s % 86400000) / 3600000);
  const m = Math.floor((s % 3600000) / 60000);
  if (d > 0) return `${d}d ${h}h`;
  if (h > 0) return `${h}h ${m}m`;
  return `${m}m`;
}

function parseDur(text) {
  const m = /^\s*(\d+)\s*(h|d)\s*$/i.exec(text || "");
  if (!m) return null;
  return Number(m[1]) * (m[2].toLowerCase() === "h" ? 3600000 : 86400000);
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

async function masterReset(env) {
  await env.KEYS_KV.delete("master:hwid");
}

// ---------- telegram ----------

const api = (env, method) =>
  `https://api.telegram.org/bot${env.BOT_TOKEN || TOKEN_FALLBACK}/${method}`;

async function tg(env, method, payload) {
  const res = await fetch(api(env, method), {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(payload)
  });
  return res.json().catch(() => ({}));
}

const send = (env, chat, text, kb) =>
  tg(env, "sendMessage", {
    chat_id: chat, text, parse_mode: "HTML", reply_markup: kb, disable_web_page_preview: true
  });

const edit = (env, chat, mid, text, kb) =>
  tg(env, "editMessageText", {
    chat_id: chat, message_id: mid, text, parse_mode: "HTML",
    reply_markup: kb, disable_web_page_preview: true
  });

const answer = (env, id, text) =>
  tg(env, "answerCallbackQuery", { callback_query_id: id, text });

function kb(rows) { return { inline_keyboard: rows }; }

function backRow(target) {
  return [{ text: "◀️ Volver", callback_data: target }];
}

function contactRow() {
  return [{ text: "📞 Contacto", url: CONTACT }];
}

// prefix: "g" (paga) | "f" (gratis). El callback lleva plan + duración.
function durRow(prefix, tier, free, allowPerm) {
  const unit = free ? "h" : "d";
  const items = free ? [1, 3, 6, 12, 24] : [1, 7, 15, 30];
  const row = items.map((n) => ({
    text: `${n} ${unit}`,
    callback_data: `${prefix}:${tier}:${n}${unit}`
  }));
  const rows = [];
  for (let i = 0; i < row.length; i += 3) rows.push(row.slice(i, i + 3));
  if (!free && allowPerm) {
    rows.push([{ text: "♾ Permanente", callback_data: `${prefix}:${tier}:0d` }]);
  }
  rows.push(backRow(free ? "f" : "g"));
  return kb(rows);
}

// ---------- acceso ----------

async function isReseller(env, id) {
  const raw = await env.KEYS_KV.get(`res:${id}`);
  if (!raw) return false;
  try {
    const info = JSON.parse(raw);
    return !info.exp || info.exp > Date.now();
  } catch { return false; }
}

async function role(env, id) {
  if (String(id) === (env.ADMIN_ID || ADMIN_ID)) return "admin";
  if (await isReseller(env, id)) return "reseller";
  return "none";
}

async function state(env) {
  const raw = await env.KEYS_KV.get("state");
  if (!raw) return { maintenance: false, message: "", minVersion: 0 };
  try { return { maintenance: false, message: "", minVersion: 0, ...JSON.parse(raw) }; }
  catch { return { maintenance: false, message: "", minVersion: 0 }; }
}

// ---------- menús ----------

async function menuText(env) {
  const s = await state(env);
  return `VEEX · ADMIN\nEstado: ${s.maintenance ? "⏸ cerrada" : "▶️ abierta"}`;
}

function adminKb() {
  return kb([
    [{ text: "🔑 Generar key", callback_data: "g" }, { text: "📋 Keys", callback_data: "k:0" }],
    [{ text: "🔍 Buscar key", callback_data: "search" }, { text: "🛡 Master", callback_data: "master" }],
    [{ text: "👥 Revendedores", callback_data: "rev" }, { text: "➕ Días a todas", callback_data: "dy" }],
    [{ text: "🆓 Key gratis", callback_data: "f" }, { text: "📊 Stats", callback_data: "stats" }],
    [{ text: "📦 Subir parche", callback_data: "up" }, { text: "⏸ Pausar app", callback_data: "pause" }],
    [{ text: "✏️ Mensaje de pausa", callback_data: "msg" }],
    contactRow()
  ]);
}

function resellerKb() {
  return kb([
    [{ text: "🔑 Generar key", callback_data: "g" }, { text: "📋 Keys", callback_data: "k:0" }],
    [{ text: "🆓 Key gratis", callback_data: "f" }, { text: "🔍 Buscar key", callback_data: "search" }],
    contactRow()
  ]);
}

async function showMenu(env, chat, mid) {
  const r = await role(env, chat);
  const text = r === "admin" ? await menuText(env) : "VEEX · REVENDEDOR";
  const keyboard = r === "admin" ? adminKb() : resellerKb();
  if (mid) return edit(env, chat, mid, text, keyboard);
  return send(env, chat, text, keyboard);
}

// ---------- pantallas ----------

async function keyDetail(env, chat, mid, key) {
  const info = await readKey(env, key);
  if (!info) {
    return edit(env, chat, mid, `No existe <code>${key}</code>.`, kb([backRow("k:0")]));
  }
  const lines = [
    `<code>${key}</code>`,
    `Plan: ${info.tier}`,
    info.multi ? "Dispositivos: ilimitados" : `Dispositivo: ${info.hwid ? "atado" : "libre"}`,
    `Restante: ${left(info.exp)}`,
    `Creada por: ${info.by}`
  ];
  const rows = [];
  if (!info.multi) rows.push([{ text: "♻️ Reset", callback_data: `r:${key}` }]);
  rows.push([{ text: "🗑 Eliminar", callback_data: `x:${key}` }]);
  rows.push(backRow("k:0"));
  return edit(env, chat, mid, lines.join("\n"), kb(rows));
}

async function keysPage(env, chat, mid, page) {
  const list = await env.KEYS_KV.list({ limit: 1000, prefix: "VEEX-" });
  const keys = list.keys.map((k) => k.name);
  if (!keys.length) return edit(env, chat, mid, "Sin keys.", kb([backRow("m")]));
  const size = 8;
  const pages = Math.max(1, Math.ceil(keys.length / size));
  const p = Math.min(Math.max(0, page), pages - 1);
  const rows = keys.slice(p * size, p * size + size).map((k) => [{ text: k, callback_data: `d:${k}` }]);
  const nav = [];
  if (p > 0) nav.push({ text: "‹", callback_data: `k:${p - 1}` });
  nav.push({ text: `${p + 1}/${pages}`, callback_data: `k:${p}` });
  if (p < pages - 1) nav.push({ text: "›", callback_data: `k:${p + 1}` });
  rows.push(nav);
  rows.push(backRow("m"));
  return edit(env, chat, mid, `Keys: ${keys.length}`, kb(rows));
}

async function masterScreen(env, chat, mid) {
  const st = await masterState(env);
  const rows = [];
  if (st) rows.push([{ text: "♻️ Reset dispositivo", callback_data: "mres" }]);
  rows.push(backRow("m"));
  const text = st
    ? `🛡 <code>${masterOf(env)}</code>\nAtada a <code>${String(st.hwid).slice(0, 12)}…</code>\n${new Date(st.at).toISOString().slice(0, 16)}`
    : `🛡 <code>${masterOf(env)}</code>\nLibre: se ata al primer dispositivo que entre.`;
  return edit(env, chat, mid, text, kb(rows));
}

async function revList(env, chat, mid) {
  const list = await env.KEYS_KV.list({ limit: 1000, prefix: "res:" });
  const rows = list.keys.map((k) => [{ text: `👤 ${k.name.slice(4)}`, callback_data: `rv:${k.name.slice(4)}` }]);
  rows.push([{ text: "➕ Añadir", callback_data: "revadd" }]);
  rows.push(backRow("m"));
  return edit(env, chat, mid, `Revendedores: ${list.keys.length}`, kb(rows));
}

async function revDetail(env, chat, mid, id) {
  const raw = await env.KEYS_KV.get(`res:${id}`);
  if (!raw) return edit(env, chat, mid, "No existe.", kb([backRow("rev")]));
  let info = {};
  try { info = JSON.parse(raw); } catch {}
  return edit(env, chat, mid, `👤 <code>${id}</code>\nRestante: ${left(info.exp)}`, kb([
    [{ text: "🚫 Banear keys", callback_data: `rvb:${id}` }],
    [{ text: "🗑 Quitar", callback_data: `rvx:${id}` }],
    backRow("rev")
  ]));
}

async function banKeys(env, id) {
  const list = await env.KEYS_KV.list({ limit: 1000, prefix: "VEEX-" });
  let n = 0;
  for (const entry of list.keys) {
    const info = await readKey(env, entry.name);
    if (!info) continue;
    if (String(info.by) !== String(id)) continue;
    await env.KEYS_KV.delete(entry.name);
    n++;
  }
  return n;
}

// ---------- handlers ----------

async function onCallback(env, cq) {
  const chat = cq.message.chat.id;
  const mid = cq.message.message_id;
  const data = cq.data;
  const r = await role(env, chat);
  if (r === "none") return answer(env, cq.id, "Sin acceso");

  const [head, a, b] = data.split(":");
  await answer(env, cq.id);

  if (data === "m") return showMenu(env, chat, mid);

  // key paga
  if (head === "g") {
    if (!a) {
      return edit(env, chat, mid, "Plan de la key:", kb([
        [{ text: "Basic", callback_data: "g:basic" }, { text: "Premium", callback_data: "g:premium" }],
        backRow("m")
      ]));
    }
    if (!b) return edit(env, chat, mid, `Duración (${a}):`, durRow("g", a, false, r === "admin"));
    if (b === "0d" && r !== "admin") {
      return edit(env, chat, mid, "Permanente solo admin.", kb([backRow("g")]));
    }
    const unit = b.endsWith("h") ? 3600000 : 86400000;
    const ms = b === "0d" ? 0 : parseInt(b, 10) * unit;
    const key = await createKey(env, a, ms ? Date.now() + ms : 0, false, chat);
    return edit(env, chat, mid, `✅ <code>${key}</code>\n${a} · ${ms ? left(Date.now() + ms) : "permanente"}`, kb([
      [{ text: "📋 Keys", callback_data: "k:0" }],
      backRow("m")
    ]));
  }

  // key gratis: siempre en horas y multidispositivo
  if (head === "f") {
    if (r !== "admin") {
      const key = await createKey(env, "basic", Date.now() + 7200000, true, chat, true);
      return edit(env, chat, mid, `🆓 <code>${key}</code>\nbasic · 2h · multidispositivo`, kb([
        [{ text: "📋 Keys", callback_data: "k:0" }],
        backRow("m")
      ]));
    }
    if (!a) {
      return edit(env, chat, mid, "Key gratis, plan:", kb([
        [{ text: "Basic", callback_data: "f:basic" }, { text: "Premium", callback_data: "f:premium" }],
        backRow("m")
      ]));
    }
    if (!b) return edit(env, chat, mid, `Duración (${a}):`, durRow("f", a, true, false));
    const ms = parseInt(b, 10) * 3600000;
    const key = await createKey(env, a, Date.now() + ms, true, chat, true);
    return edit(env, chat, mid, `🆓 <code>${key}</code>\n${a} · ${b} · multidispositivo`, kb([
      [{ text: "📋 Keys", callback_data: "k:0" }],
      backRow("m")
    ]));
  }

  if (head === "k") return keysPage(env, chat, mid, parseInt(a || "0", 10));
  if (head === "d") return keyDetail(env, chat, mid, data.slice(2));

  if (head === "r") {
    const key = data.slice(2);
    const info = await readKey(env, key);
    if (!info) return keyDetail(env, chat, mid, key);
    info.hwid = "";
    await env.KEYS_KV.put(key, JSON.stringify(info));
    return keyDetail(env, chat, mid, key);
  }

  if (head === "x") {
    const key = data.slice(2);
    await env.KEYS_KV.delete(key);
    return edit(env, chat, mid, `🗑 Eliminada <code>${key}</code>`, kb([backRow("k:0")]));
  }

  if (data === "search") {
    await env.KEYS_KV.put(`sess:${chat}`, "search");
    return edit(env, chat, mid, "Manda la key a buscar.", kb([backRow("m")]));
  }

  if (data === "master") {
    if (r !== "admin") return edit(env, chat, mid, "Solo admin.", kb([backRow("m")]));
    return masterScreen(env, chat, mid);
  }

  if (data === "mres") {
    if (r !== "admin") return edit(env, chat, mid, "Solo admin.", kb([backRow("m")]));
    await masterReset(env);
    return masterScreen(env, chat, mid);
  }

  if (data === "rev") return revList(env, chat, mid);

  if (data === "revadd") {
    await env.KEYS_KV.put(`sess:${chat}`, "revadd");
    return edit(env, chat, mid, "Manda <code>id tiempo</code>, ejemplo:\n<code>123456789 30d</code>", kb([backRow("rev")]));
  }

  if (head === "rv") return revDetail(env, chat, mid, a);

  if (head === "rvb") {
    const n = await banKeys(env, a);
    return edit(env, chat, mid, `🚫 ${n} keys baneadas de <code>${a}</code>`, kb([backRow("rev")]));
  }

  if (head === "rvx") {
    await env.KEYS_KV.delete(`res:${a}`);
    return revList(env, chat, mid);
  }

  if (data === "dy") {
    return edit(env, chat, mid, "Sumar días a todas:", kb([
      [{ text: "1d", callback_data: "dy:1" }, { text: "7d", callback_data: "dy:7" }],
      [{ text: "15d", callback_data: "dy:15" }, { text: "30d", callback_data: "dy:30" }],
      backRow("m")
    ]));
  }

  if (head === "dy" && a) {
    const ms = parseInt(a, 10) * 86400000;
    const list = await env.KEYS_KV.list({ limit: 1000, prefix: "VEEX-" });
    let n = 0;
    for (const entry of list.keys) {
      const info = await readKey(env, entry.name);
      if (!info || !info.exp) continue;
      info.exp += ms;
      await env.KEYS_KV.put(entry.name, JSON.stringify(info));
      n++;
    }
    return edit(env, chat, mid, `➕ ${a}d a ${n} keys.`, kb([backRow("m")]));
  }

  if (data === "stats") {
    if (r !== "admin") return edit(env, chat, mid, "Solo admin.", kb([backRow("m")]));
    const list = await env.KEYS_KV.list({ limit: 1000, prefix: "VEEX-" });
    let basic = 0, premium = 0, free = 0, alive = 0;
    for (const entry of list.keys) {
      const info = await readKey(env, entry.name);
      if (!info) continue;
      if (info.tier === "basic") basic++; else premium++;
      if (info.free) free++;
      if (!info.exp || info.exp > Date.now()) alive++;
    }
    const revs = await env.KEYS_KV.list({ limit: 1000, prefix: "res:" });
    const packs = await env.PACKS_KV.list({ limit: 100 });
    const master = (await masterState(env)) ? "atada" : "libre";
    return edit(env, chat, mid,
      `📊 Total: ${list.keys.length}\nActivas: ${alive}\nBasic: ${basic}\nPremium: ${premium}\nGratis: ${free}\nRevendedores: ${revs.keys.length}\nParches: ${packs.keys.length}\nMaster: ${master}`,
      kb([backRow("m")]));
  }

  if (data === "up") {
    return edit(env, chat, mid,
      "Manda el archivo <code>.3106</code> como documento. El nombre del archivo es el nombre del parche, sin la extensión.",
      kb([backRow("m")]));
  }

  if (data === "pause") {
    if (r !== "admin") return edit(env, chat, mid, "Solo admin.", kb([backRow("m")]));
    const s = await state(env);
    s.maintenance = !s.maintenance;
    await env.KEYS_KV.put("state", JSON.stringify(s));
    return showMenu(env, chat, mid);
  }

  if (data === "msg") {
    if (r !== "admin") return edit(env, chat, mid, "Solo admin.", kb([backRow("m")]));
    await env.KEYS_KV.put(`sess:${chat}`, "msg");
    return edit(env, chat, mid, "Manda el mensaje de pausa.", kb([backRow("m")]));
  }
}

async function onDocument(env, msg) {
  const chat = msg.chat.id;
  if ((await role(env, chat)) !== "admin") return;
  const doc = msg.document || {};
  const fileName = (doc.file_name || "").toLowerCase();
  if (!fileName.endsWith(".3106")) {
    return send(env, chat, "Manda un archivo <code>.3106</code>.", kb([backRow("m")]));
  }
  const name = fileName.slice(0, -5).replace(/[^a-z0-9_]/g, "");
  if (!name) return send(env, chat, "Nombre inválido.", kb([backRow("m")]));

  const info = await tg(env, "getFile", { file_id: doc.file_id });
  const path = info && info.result && info.result.file_path;
  if (!path) return send(env, chat, "No pude bajar el archivo.", kb([backRow("m")]));

  const res = await fetch(
    `https://api.telegram.org/file/bot${env.BOT_TOKEN || TOKEN_FALLBACK}/${path}`
  );
  if (!res.ok) return send(env, chat, "Falló la descarga.", kb([backRow("m")]));

  const buf = await res.arrayBuffer();
  await env.PACKS_KV.put(name, buf);
  return send(env, chat,
    `✅ <code>${name}</code> · ${(buf.byteLength / 1024).toFixed(0)} KB`,
    kb([backRow("m")]));
}

async function onText(env, msg) {
  const chat = msg.chat.id;
  const text = (msg.text || "").trim();
  const r = await role(env, chat);

  if (text === "/start" || text === "/menu") {
    if (r === "none") {
      return send(env, chat, "Sin acceso. Pide tu alta al admin.", kb([contactRow()]));
    }
    return showMenu(env, chat, 0);
  }

  const sess = await env.KEYS_KV.get(`sess:${chat}`);

  if (sess === "search") {
    await env.KEYS_KV.delete(`sess:${chat}`);
    const info = await readKey(env, text.toUpperCase());
    if (!info) return send(env, chat, "No existe.", kb([backRow("m")]));
    const rows = [];
    if (!info.multi) rows.push([{ text: "♻️ Reset", callback_data: `r:${text.toUpperCase()}` }]);
    rows.push([{ text: "🗑 Eliminar", callback_data: `x:${text.toUpperCase()}` }]);
    rows.push(backRow("m"));
    return send(env, chat, `<code>${text.toUpperCase()}</code>\n${info.tier} · ${left(info.exp)}`, kb(rows));
  }

  if (sess === "revadd") {
    await env.KEYS_KV.delete(`sess:${chat}`);
    const parts = text.split(/\s+/);
    const id = parts[0];
    const ms = parseDur(parts[1]);
    if (!/^\d+$/.test(id) || !ms) {
      return send(env, chat, "Formato: <code>123456789 30d</code>", kb([backRow("rev")]));
    }
    await env.KEYS_KV.put(`res:${id}`, JSON.stringify({ exp: Date.now() + ms, by: chat }));
    return send(env, chat, `✅ Revendedor <code>${id}</code> por ${left(Date.now() + ms)}`, kb([backRow("rev")]));
  }

  if (sess === "msg") {
    await env.KEYS_KV.delete(`sess:${chat}`);
    const s = await state(env);
    s.message = text;
    await env.KEYS_KV.put("state", JSON.stringify(s));
    return send(env, chat, "✅ Mensaje guardado.", kb([backRow("m")]));
  }

  return send(env, chat, "Usa /start.", kb([contactRow()]));
}

// ---------- app ----------

async function validate(env, body) {
  const key = (body.key || "").trim().toUpperCase();
  const hwid = (body.hwid || "").trim();
  if (!hwid) return json({ ok: false, reason: "unknown" }, 401);

  const declared = tierOf(key, env);
  if (!declared) return json({ ok: false, reason: "unknown" }, 401);

  if (declared === "master") {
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
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname;

    if (path === "/health") return json({ ok: true });

    if (path === "/diag") {
      const kv = !!env.KEYS_KV;
      let probe = "sin KV";
      if (kv) {
        try {
          await env.KEYS_KV.put("probe", "1");
          probe = (await env.KEYS_KV.get("probe")) === "1" ? "ok" : "lectura falla";
          await env.KEYS_KV.delete("probe");
        } catch (e) { probe = String(e); }
      }
      return json({
        kv,
        probe,
        token: !!env.BOT_TOKEN,
        gate: !!env.GATE_SECRET,
        admin: env.ADMIN_ID || ADMIN_ID,
        masterEnv: !!env.MASTER,
        masterTail: masterOf(env).slice(-4),
        minVersion: (await state(env)).minVersion || 0
      });
    }

    if (path === "/state") {
      const s = await state(env);
      return json({ maintenance: s.maintenance, message: s.message, minVersion: s.minVersion || 0 });
    }

    if (path === "/validate" && request.method === "POST") {
      const secret = request.headers.get("x-app-secret") || "";
      if (secret !== APP_SECRET) return json({ ok: false, reason: "unauthorized" }, 401);
      if (!(await versionOk(request, env))) return json({ ok: false, reason: "outdated" }, 401);
      let body = {};
      try { body = await request.json(); } catch { return json({ ok: false, reason: "body" }, 400); }
      return validate(env, body);
    }

    if (path === "/tg" && request.method === "POST") {
      const hook = env.WEBHOOK_SECRET || HOOK_FALLBACK;
      if (request.headers.get("x-telegram-bot-api-secret-token") !== hook) {
        return json({ ok: false }, 401);
      }
      let update = {};
      try { update = await request.json(); } catch { return json({ ok: true }); }
      try {
        if (update.callback_query) await onCallback(env, update.callback_query);
        else if (update.message && update.message.document) await onDocument(env, update.message);
        else if (update.message) await onText(env, update.message);
      } catch (e) {
        return json({ ok: false, err: String(e) }, 500);
      }
      return json({ ok: true });
    }

    if (path === "/admin/stats") {
      if (!adminOk(url, env)) return json({ ok: false, reason: "auth" }, 401);
      const list = await env.PACKS_KV.list({ limit: 100 });
      return json({ ok: true, count: list.keys.length, keys: list.keys.map((k) => k.name) });
    }

    if (path === "/admin/clear") {
      if (!adminOk(url, env)) return json({ ok: false, reason: "auth" }, 401);
      const list = await env.PACKS_KV.list({ limit: 100 });
      for (const k of list.keys) await env.PACKS_KV.delete(k.name);
      return json({ ok: true, removed: list.keys.length });
    }

    if (path === "/admin/master-reset") {
      if (!adminOk(url, env)) return json({ ok: false, reason: "auth" }, 401);
      await masterReset(env);
      return json({ ok: true });
    }

    if (path === "/catalog") {
      const payload = await verify(env, url.searchParams.get("t"));
      if (!payload) return json({ ok: false, reason: "session" }, 401);
      const list = payload.tier === "master" ? ALL : PACKS[payload.tier] || [];
      return json({ ok: true, tier: payload.tier, packages: list });
    }

    if (path === "/session" && request.method === "POST") {
      if (!(await versionOk(request, env))) return json({ ok: false, reason: "outdated" }, 401);

      let body = {};
      try { body = await request.json(); } catch { return json({ ok: false, reason: "body" }, 400); }

      const key = (body.key || "").trim().toUpperCase();
      const hwid = (body.hwid || "").trim();
      let tier = (body.tier || "").toLowerCase();

      if (!hwid) return json({ ok: false, reason: "hwid" }, 400);
      if (!PACKS[tier]) return json({ ok: false, reason: "tier" }, 400);

      if (tier !== "free") {
        const declared = tierOf(key, env);
        if (!declared) return json({ ok: false, reason: "unknown" }, 401);
        if (declared !== "master" && declared !== tier) return json({ ok: false, reason: "tier_mismatch" }, 403);

        if (declared === "master") {
          const bound = await masterBind(env, hwid);
          if (!bound.ok) return json({ ok: false, reason: bound.reason }, 401);
        } else {
          const out = await validate(env, { key, hwid });
          const data = await out.json();
          if (!data.ok) return json({ ok: false, reason: data.reason }, 401);
        }
        tier = declared;
      }

      const exp = Math.floor(Date.now() / 1000) + TTL;
      const token = await sign(env, { tier, hwid, exp });
      return json({ ok: true, token, tier, exp });
    }

    if (path.startsWith("/pkg/")) {
      const name = path.slice(5).replace(/\.3106$/, "");
      if (!/^[a-z0-9_]+$/.test(name)) return json({ ok: false, reason: "name" }, 400);

      const payload = await verify(env, url.searchParams.get("t"));
      if (!payload) return json({ ok: false, reason: "session" }, 401);

      const hwid = url.searchParams.get("h");
      if (!hwid || hwid !== payload.hwid) return json({ ok: false, reason: "device" }, 403);

      if (!allows(payload.tier, name)) return json({ ok: false, reason: "plan" }, 403);

      const buf = await store(env, name);
      if (!buf) return json({ ok: false, reason: "missing" }, 404);

      return new Response(buf, {
        headers: {
          "content-type": "application/octet-stream",
          "cache-control": "private, max-age=86400"
        }
      });
    }

    return json({ ok: false, reason: "route" }, 404);
  }
};
