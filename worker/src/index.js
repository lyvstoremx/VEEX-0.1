// VEEX · worker — gratis por dispositivo en la app, ventas y moderación en el bot
// App: /health /diag /state /validate /session /catalog /foto/<n> /video/<n> /pkg/<n> /free/status /free/issue
// Bot: panel admin, revendedores, anti-link, bienvenidas, promos

const APP_SECRET = "VEEX-APP-K3X9";
const ADMIN_ID = "8426713423";
const CANAL = "@levibrouhs";
const GRUPO_URL = "https://t.me/brouhscheat";
const CONTACT = "https://t.me/levibrouh";
const BOT = "https://t.me/Brouhsresellers_bot";
const MASTER_FALLBACK = "LEVI-9F4K-2XQ7-R3MZ";
const TOKEN_FALLBACK = "9265451183:AAGkhPWPfqZRDg1lEx6a5qiOXk1XCEaaNhM";
const PACK_PWD_FALLBACK = "9";

// la key de 2 horas no amarra dispositivo, las demás sí
const LIBRE_MS = 2 * 3600000;

// horas de la key gratis -> horas de castigo
const HOURS = { 2: 6 };

// la gratis lleva los mismos bloques que la paga, solo con FREE
const FREE_RE = /^VEEX-FREE(?:-[A-Z0-9]{4}){5}$/;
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
const pwdOf = (env) => env.PACK_PWD || PACK_PWD_FALLBACK;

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

// ---------- paquetes ----------
// los de la gratis viven en "free/", los de la paga en la raíz.

async function pkgGet(env, name, prefix = "") {
  const base = name.endsWith(".3106") ? name.slice(0, -5) : name;
  const tries = [prefix + base + ".3106", prefix + base];
  try {
    if (env.PKG) {
      for (const key of tries) {
        const obj = await env.PKG.get(key);
        if (obj) return obj.arrayBuffer();
      }
    }
  } catch {}
  if (prefix) return null;
  return (await env.PACKS_KV.get(base, "arrayBuffer")) || null;
}

async function pkgPut(env, name, buf, prefix = "") {
  if (!env.PKG) throw new Error("sin binding PKG");
  await env.PKG.put(prefix + name, buf);
}

async function pkgDelete(env, name, prefix = "") {
  const base = name.endsWith(".3106") ? name.slice(0, -5) : name;
  const tries = [prefix + base, prefix + base + ".3106"];
  let n = 0;
  try {
    if (env.PKG) {
      for (const key of tries) {
        const head = await env.PKG.head(key);
        if (head) {
          await env.PKG.delete(key);
          n++;
        }
      }
    }
  } catch {}
  if (!prefix) {
    try {
      for (const key of [base, base + ".3106"]) {
        const got = await env.PACKS_KV.get(key);
        if (got) {
          await env.PACKS_KV.delete(key);
          n++;
        }
      }
    } catch {}
  }
  return n;
}

async function pkgNames(env, prefix = "") {
  const out = new Set();
  let err = null;
  try {
    if (!env.PKG) throw new Error("sin binding PKG");
    let cursor;
    do {
      const listed = await env.PKG.list({ cursor, limit: 1000, prefix });
      for (const o of listed.objects) {
        const full = String(o.key || "");
        if (!prefix && full.includes("/")) continue;
        const k = full.split("/").pop();
        if (k && k.endsWith(".3106")) out.add(k.slice(0, -5));
      }
      cursor = listed.truncated ? listed.cursor : undefined;
    } while (cursor);
  } catch (e) {
    err = String((e && e.message) || e);
  }
  if (!prefix) {
    try {
      const list = await env.PACKS_KV.list({ limit: 1000 });
      for (const k of list.keys) {
        const n = k.name.split("/").pop();
        if (n && n.endsWith(".3106")) out.add(n.slice(0, -5));
      }
    } catch {}
  }
  return { names: [...out].sort(), err };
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
    ? `VEEX-FREE-${block(4)}-${block(4)}-${block(4)}-${block(4)}-${block(4)}`
    : `VEEX-${block(4)}-${block(4)}-${block(4)}-${block(4)}-${block(4)}`;
  const dur = opts.dur || 0;
  await putKey(env, key, {
    exp: dur ? Date.now() + dur : 0,
    dur,
    free: !!opts.free,
    multi: dur === LIBRE_MS,
    hwid: opts.hwid || "",
    by: String(by || 0),
    created: Date.now()
  });
  return key;
}

// solo suelta el aparato, el tiempo sigue igual.
// borra antes de escribir para que la caché de KV no devuelva el aparato viejo.
async function resetKey(env, key) {
  const nombres = [key, `k:${key}`];
  let hit = false;
  for (const n of nombres) {
    const raw = await env.KEYS_KV.get(n);
    if (!raw) continue;
    let info = {};
    try {
      info = JSON.parse(raw);
    } catch {
      continue;
    }
    info.hwid = "";
    const body = JSON.stringify(info);
    await env.KEYS_KV.delete(n);
    await env.KEYS_KV.put(n, body);
    hit = true;
  }
  return hit;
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

// ---------- invitaciones ----------

async function checkRef(env, chat) {
  const ref = await env.KEYS_KV.get(`ref:${chat}`);
  if (!ref) return "none";
  if (await env.KEYS_KV.get(`refdone:${chat}`)) return "none";
  const m = await tg(env, "getChatMember", { chat_id: CANAL, user_id: chat });
  const st = m?.result?.status;
  if (!st || st === "left" || st === "kicked") return "pending";

  await env.KEYS_KV.put(`refdone:${chat}`, "1");

  const key = await createKey(env, { dur: 86400000, hours: 24, free: true }, ref);
  await env.KEYS_KV.put(`free:${ref}`, key);

  const total = Number((await env.KEYS_KV.get(`refcount:${ref}`)) || 0) + 1;
  await env.KEYS_KV.put(`refcount:${ref}`, String(total));

  await send(
    env,
    ref,
    `🎁 <b>KEY GRATIS · 1 DÍA</b>\n\nTu invitado entró al canal. Llevas ${total}.\n\n<code>${key}</code>\n\nUn solo dispositivo.`,
    kb([backRow("m")])
  );
  return "ok";
}

// ---------- menús ----------

const WELCOME = `🖤 <b>VEEX</b>

La key gratis se saca dentro de la app.
Aquí puedes comprar o ser revendedor.

Elige:`;

function publicKb() {
  return kb([
    [{ text: "🆓 KEY GRATIS · 1 DÍA", callback_data: "free" }],
    [{ text: "🔓 LIBERAR MI DISPOSITIVO", callback_data: "reset" }],
    [{ text: "💳 COMPRAR KEY", url: CONTACT }],
    [{ text: "🤝 SER REVENDEDOR", url: CONTACT }],
    [{ text: "📢 CANAL", url: "https://t.me/levibrouhs" }, { text: "💬 GRUPO", url: GRUPO_URL }],
    contactRow()
  ]);
}

function adminKb() {
  return kb([
    [{ text: "🔑 Generar key", callback_data: "g" }, { text: "📋 Keys", callback_data: "k:0" }],
    [{ text: "🔍 Buscar key", callback_data: "search" }, { text: "🛡 Master", callback_data: "master" }],
    [{ text: "🆓 Gratis manual", callback_data: "f" }, { text: "📊 Stats", callback_data: "stats" }],
    [{ text: "👥 Revendedores", callback_data: "rev" }, { text: "📣 Promos", callback_data: "promo" }],
    [{ text: "📦 Subir parche", callback_data: "up" }, { text: "🗑 Borrar parche", callback_data: "dp" }],
    [{ text: "⏸ Estado", callback_data: "toggle" }],
    contactRow()
  ]);
}

const RES_TEXT = `🤝 <b>VEEX · REVENDEDOR</b>

Crea keys de 1 día, 7 días, 15 días o 1 mes.
Cada key queda amarrada a un solo dispositivo.
Puedes liberarla o borrarla.`;

function resKb() {
  return kb([
    [{ text: "1 DÍA", callback_data: "rg:1d" }, { text: "7 DÍAS", callback_data: "rg:7d" }],
    [{ text: "15 DÍAS", callback_data: "rg:15d" }, { text: "1 MES", callback_data: "rg:30d" }],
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

// ---------- parches: lista para borrar ----------

async function pkgListMenu(env, chat, mid, tier = "paid") {
  const prefix = tier === "free" ? "free/" : "";
  const p = await pkgNames(env, prefix);
  const titulo = tier === "free" ? "🆓 GRATIS" : "💎 PAGA";
  if (!p.names.length) return edit(env, chat, mid, `${titulo}\n\nNo hay parches.`, kb([backRow("dp")]));
  const rows = p.names.slice(0, 40).map((n) => [{ text: `🗑 ${n}`, callback_data: `dl:${tier}:${n}` }]);
  rows.push(backRow("dp"));
  const aviso = p.err ? `\n⚠️ ${p.err}` : "";
  return edit(
    env,
    chat,
    mid,
    `${titulo} · ${p.names.length}${aviso}\n\nToca uno para borrarlo.`,
    kb(rows)
  );
}

// ---------- keys: detalle ----------

async function keyDetail(env, chat, mid, key, back) {
  const info = await readKey(env, key);
  if (!info) return edit(env, chat, mid, "No existe.", kb([backRow(back)]));
  const r = await role(env, chat);
  const puede = r === "admin" || info.by === String(chat);
  const rows = [];
  if (puede) {
    rows.push([{ text: "🔓 Liberar dispositivo", callback_data: `rst:${key}` }]);
    rows.push([{ text: "🗑 Eliminar", callback_data: `x:${key}` }]);
  }
  rows.push(backRow(back));
  const aparato = info.multi ? "varios dispositivos" : info.hwid ? "1 dispositivo" : "libre";
  return edit(
    env,
    chat,
    mid,
    `<code>${key}</code>\n${info.free ? "gratis" : "paga"} · ${left(info.exp)} · ${aparato}`,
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
  const pagas = await pkgNames(env, "");
  const libres = await pkgNames(env, "free/");
  return `📊 <b>Stats</b>\n\nKeys vivas: ${vivas}\nDe esas gratis: ${gratis}\nTotal registradas: ${todas.length}\nRevendedores: ${res.keys.length}\nParches paga: ${pagas.names.length}\nParches gratis: ${libres.names.length}\nminVersion: ${s.minVersion || 0}`;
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

// ---------- callbacks ----------

async function onCallback(env, cq) {
  const chat = cq.message.chat.id;
  const mid = cq.message.message_id;
  const data = cq.data || "";
  const r = await role(env, chat);
  const [head, a] = data.split(":");
  await ack(env, cq.id);

  if (data === "m") return menu(env, chat, mid);

  if (data === "reset") {
    await env.KEYS_KV.put(`sess:${chat}`, "reset", { expirationTtl: 300 });
    return edit(
      env,
      chat,
      mid,
      `🔓 <b>LIBERAR DISPOSITIVO</b>\n\nManda tu key y la libero de este teléfono.\n\nLa paga tiene 5 liberaciones por key.\nLa gratis, 1.`,
      kb([backRow("m")])
    );
  }

  if (data === "free") {
    const ya = await env.KEYS_KV.get(`free:${chat}`);
    if (ya) {
      const info = await readKey(env, ya);
      if (info && (!info.exp || info.exp > Date.now())) {
        return edit(
          env,
          chat,
          mid,
          `🆓 Ya tienes tu key gratis:\n\n<code>${ya}</code>\nVence en ${left(info.exp)}\n\nUn solo dispositivo.`,
          kb([backRow("m")])
        );
      }
    }
    const link = `https://t.me/Brouhsresellers_bot?start=ref_${chat}`;
    return edit(
      env,
      chat,
      mid,
      `🎁 <b>KEY GRATIS · 1 DÍA</b>\n\nInvita a una persona al canal y te doy tu key.\n\n1. Comparte tu link.\n2. La persona entra al canal.\n3. Ella vuelve a abrir el bot y te llega la key aquí.\n\nTu link:\n<code>${link}</code>`,
      kb([
        [{ text: "📢 ENTRAR AL CANAL", url: "https://t.me/levibrouhs" }],
        backRow("m")
      ])
    );
  }

  if (head === "d") return keyDetail(env, chat, mid, data.slice(2), r === "reseller" ? "rk:0" : "k:0");

  if (head === "rst") {
    const ok = await resetKey(env, data.slice(4));
    return edit(
      env,
      chat,
      mid,
      ok ? "🔓 Dispositivo liberado. El tiempo sigue corriendo igual." : "No existe.",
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
        "Duración:\n\nLa de 2h no amarra dispositivo. Las demás sí.",
        kb([
          [{ text: "1h", callback_data: "gd:1h" }, { text: "2h libre", callback_data: "gd:2h" }],
          [{ text: "1d", callback_data: "gd:1d" }, { text: "7d", callback_data: "gd:7d" }],
          [{ text: "15d", callback_data: "gd:15d" }, { text: "30d", callback_data: "gd:30d" }],
          [{ text: "♾", callback_data: "gd:0d" }],
          backRow("m")
        ])
      );
    }
    if (head === "gd") {
      const ms = a === "0d" ? 0 : parseDur(a);
      const key = await createKey(env, { dur: ms }, chat);
      const nota = ms === LIBRE_MS ? "varios dispositivos" : "1 dispositivo";
      return edit(
        env,
        chat,
        mid,
        `✅ <code>${key}</code>\n${ms ? left(Date.now() + ms) : "permanente"} · ${nota}`,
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
        "Gratis manual de 1 día:",
        kb([[{ text: "Crear 1 día", callback_data: "gf:24" }], backRow("m")])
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
      return edit(
        env,
        chat,
        mid,
        "¿A qué plan va el parche?",
        kb([
          [{ text: "🆓 GRATIS", callback_data: "up:free" }, { text: "💎 PAGA", callback_data: "up:paid" }],
          backRow("m")
        ])
      );
    }
    if (head === "up" && (a === "free" || a === "paid")) {
      await env.KEYS_KV.put(`sess:${chat}`, `up_${a}`, { expirationTtl: 600 });
      const p = await pkgNames(env, a === "free" ? "free/" : "");
      return edit(
        env,
        chat,
        mid,
        `📦 Manda el archivo .3106 para <b>${a === "free" ? "GRATIS" : "PAGA"}</b>.\n\nAhora hay: ${p.names.length}`,
        kb([backRow("m")])
      );
    }
    if (data === "dp") {
      return edit(
        env,
        chat,
        mid,
        "¿Qué lista borro?",
        kb([
          [{ text: "🆓 GRATIS", callback_data: "dp:free" }, { text: "💎 PAGA", callback_data: "dp:paid" }],
          backRow("m")
        ])
      );
    }
    if (head === "dp" && (a === "free" || a === "paid")) return pkgListMenu(env, chat, mid, a);
    if (head === "dl") {
      const partes = data.split(":");
      const tier = partes[1] === "free" ? "free" : "paid";
      const name = partes.slice(2).join(":");
      const n = await pkgDelete(env, name, tier === "free" ? "free/" : "");
      return edit(
        env,
        chat,
        mid,
        n ? `🗑 Borrado: <code>${name}</code>` : `No estaba: <code>${name}</code>`,
        kb([backRow(`dp:${tier}`)])
      );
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
    if (head === "pdel") {
      const list = await promoList(env);
      list.splice(Number(a), 1);
      await env.KEYS_KV.put("promo:list", JSON.stringify(list));
      return edit(
        env,
        chat,
        mid,
        "🗑 Borrado.",
        kb([[{ text: "📋 Ver textos", callback_data: "p:list" }], backRow("promo")])
      );
    }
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
        await promoSend(env, "PRUEBA · key gratis en la app");
        return edit(env, chat, mid, "Enviada.", kb([backRow("promo")]));
      }
      if (a === "add") {
        await env.KEYS_KV.put(`sess:${chat}`, "promo", { expirationTtl: 300 });
        return edit(env, chat, mid, "Manda el texto.", kb([backRow("promo")]));
      }
      if (a === "list") {
        const list = await promoList(env);
        if (!list.length) return edit(env, chat, mid, "Vacío", kb([backRow("promo")]));
        const cuerpo = list.map((t, i) => `${i + 1}. ${t}`).join("\n\n");
        const botones = list.map((_, i) => ({ text: `🗑 ${i + 1}`, callback_data: `pdel:${i}` }));
        const rows = [];
        for (let i = 0; i < botones.length; i += 4) rows.push(botones.slice(i, i + 4));
        rows.push(backRow("promo"));
        return edit(env, chat, mid, cuerpo, kb(rows));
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

  if (r === "admin" && msg.document) {
    const name = (msg.document.file_name || "").trim();
    if (!/^[A-Za-z0-9_\-\.]+\.(3106|jpg|mp4|mov)$/.test(name)) {
      return send(
        env,
        chat,
        "Nombre inválido. Tiene que terminar en <code>.3106</code>, <code>.jpg</code>, <code>.mp4</code> o <code>.mov</code>.",
        kb([backRow("m")])
      );
    }
    const tierSess = await env.KEYS_KV.get(`sess:${chat}`);
    const esGratis = tierSess === "up_free";
    const prefix = esGratis ? "free/" : "";
    if (tierSess === "up_free" || tierSess === "up_paid") {
      await env.KEYS_KV.delete(`sess:${chat}`);
    }
    const info = await tg(env, "getFile", { file_id: msg.document.file_id });
    const path = info?.result?.file_path;
    if (!path) return send(env, chat, "Falló la descarga.", kb([backRow("m")]));
    const res = await fetch(`https://api.telegram.org/file/bot${tokenOf(env)}/${path}`);
    if (!res.ok) return send(env, chat, "Falló la descarga.", kb([backRow("m")]));
    const buf = await res.arrayBuffer();
    try {
      await pkgPut(env, name, buf, prefix);
    } catch (e) {
      return send(
        env,
        chat,
        `❌ No subió: ${String((e && e.message) || e)}.\nArregla el binding PKG.`,
        kb([backRow("m")])
      );
    }
    return send(
      env,
      chat,
      `✅ <code>${name}</code> · ${(buf.byteLength / 1024).toFixed(0)} KB · ${esGratis ? "GRATIS" : "PAGA"}`,
      kb([backRow("m")])
    );
  }

  if (text === "/id") return send(env, chat, `<code>${chat}</code>`);

  if (text.startsWith("/start")) {
    const payload = text.split(/\s+/)[1] || "";
    if (payload.startsWith("ref_")) {
      const ref = payload.slice(4);
      if (ref && ref !== String(chat)) {
        await env.KEYS_KV.put(`ref:${chat}`, ref, { expirationTtl: 2592000 });
      }
    }
    const refState = await checkRef(env, chat);
    if (refState === "pending") {
      return send(
        env,
        chat,
        "Para que tu invitación cuente, entra al canal y vuelve a abrir el bot.",
        kb([[{ text: "📢 ENTRAR AL CANAL", url: "https://t.me/levibrouhs" }]])
      );
    }
    if (refState === "ok") {
      return send(
        env,
        chat,
        "✅ Listo, tu invitación ya contó. Tu invitado ya tiene su key.",
        kb([[{ text: "📢 CANAL", url: "https://t.me/levibrouhs" }]])
      );
    }
    if (payload === "gratis") {
      const link = `https://t.me/Brouhsresellers_bot?start=ref_${chat}`;
      return send(
        env,
        chat,
        `🎁 <b>KEY GRATIS · 1 DÍA</b>\n\nInvita a una persona al canal y te doy tu key.\n\n1. Comparte tu link.\n2. La persona entra al canal.\n3. Ella vuelve a abrir el bot y te llega la key aquí.\n\nTu link:\n<code>${link}</code>`,
        kb([
          [{ text: "📢 ENTRAR AL CANAL", url: "https://t.me/levibrouhs" }],
          contactRow()
        ])
      );
    }
    return menu(env, chat, 0);
  }
  if (text === "/menu") {
    await checkRef(env, chat);
    return menu(env, chat, 0);
  }
  if (text === "/gratis" || text === "/key") {
    return send(
      env,
      chat,
      "La key gratis se saca dentro de la app.",
      kb([[{ text: "💳 COMPRAR", url: CONTACT }]])
    );
  }

  if (r === "admin" && text === "/parches") {
    return edit(
      env,
      chat,
      0,
      "¿Qué lista?",
      kb([
        [{ text: "🆓 GRATIS", callback_data: "dp:free" }, { text: "💎 PAGA", callback_data: "dp:paid" }],
        backRow("m")
      ])
    );
  }

  if (r === "admin" && text.startsWith("/borrar")) {
    const partes = text.split(/\s+/);
    const tier = partes[1] === "free" ? "free" : "paid";
    const name = partes[1] === "free" ? partes[2] : partes[1];
    if (!name) return send(env, chat, "Uso: <code>/borrar aim_head.3106</code> o <code>/borrar free aim_head.3106</code>");
    const n = await pkgDelete(env, name.replace(/\.3106$/, ""), tier === "free" ? "free/" : "");
    return send(env, chat, n ? `🗑 Borrado: <code>${name}</code>` : "No estaba.");
  }

  if (r === "admin" && text === "/diag") {
    const p = await pkgNames(env, "");
    const f = await pkgNames(env, "free/");
    return send(
      env,
      chat,
      `kv ${!!env.KEYS_KV}\nr2 ${!!env.PKG}\npkgs ${p.names.length}${p.err ? ` err ${p.err}` : ""}\nfree ${f.names.length}\nmasterTail ${masterOf(env).slice(-4)}\nminVersion ${(await state(env)).minVersion || 0}\ngrupo ${env.GRUPO || "falta"}\nadmin ${adminOf(env)}\npwd ${pwdOf(env)}`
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
      await promoSend(env, "PRUEBA · key gratis en la app");
      return send(env, chat, "Enviada");
    }
    return send(env, chat, "/promo on|off|cada N|add|list|del|test");
  }

  const sess = await env.KEYS_KV.get(`sess:${chat}`);
  if (sess === "reset") {
    await env.KEYS_KV.delete(`sess:${chat}`);
    const k = text.toUpperCase();
    const info = await readKey(env, k);
    if (!info) return send(env, chat, "No existe esa key.", kb([backRow("m")]));
    const esGratis = FREE_RE.test(k);
    const max = esGratis ? 1 : 5;
    const usados = Number((await env.KEYS_KV.get(`rst:${k}`)) || 0);
    if (usados >= max) {
      return send(
        env,
        chat,
        `Ya usaste las ${max} liberaciones de esa key.`,
        kb([backRow("m")])
      );
    }
    await resetKey(env, k);
    await env.KEYS_KV.put(`rst:${k}`, String(usados + 1));
    return send(
      env,
      chat,
      `🔓 Listo, tu dispositivo quedó libre.\n\n<code>${k}</code>\nLiberaciones usadas: ${usados + 1}/${max}`,
      kb([backRow("m")])
    );
  }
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
  if (!info.multi) {
    if (info.hwid && info.hwid !== hwid) return json({ ok: false, reason: "device_mismatch" }, 401);
    if (!info.hwid) {
      info.hwid = hwid;
      await putKey(env, key, info);
    }
  }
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
    if (!info.multi) {
      if (info.hwid && info.hwid !== hwid) return json({ ok: false, reason: "device_mismatch" }, 401);
      if (!info.hwid) {
        info.hwid = hwid;
        await putKey(env, key, info);
      }
    }
  }

  const token = block(24).toLowerCase() + block(24).toLowerCase();
  await env.KEYS_KV.put(`tok:${token}`, JSON.stringify({ hwid, key }), { expirationTtl: 86400 });
  return json({ ok: true, token, pwd: pwdOf(env) });
}

async function tokenInfo(env, token, hwid) {
  if (!token || !hwid) return null;
  const raw = await env.KEYS_KV.get(`tok:${token}`);
  if (!raw) return null;
  try {
    const info = JSON.parse(raw);
    return info.hwid === hwid ? info : null;
  } catch {
    return null;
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
      const p = await pkgNames(env, "");
      const f = await pkgNames(env, "free/");
      return json({
        kv,
        probe,
        r2: !!env.PKG,
        pkgs: p.names.length,
        freePkgs: f.names.length,
        pkgErr: p.err,
        token: !!env.BOT_TOKEN,
        masterTail: masterOf(env).slice(-4),
        minVersion: (await state(env)).minVersion || 0,
        grupo: env.GRUPO || null,
        admin: adminOf(env),
        pwd: pwdOf(env)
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

    if (path === "/free/status") {
      const h = request.headers.get("h") || url.searchParams.get("h") || "";
      if (!h) return json({ ok: false, reason: "hwid" }, 400);
      const cd = Number((await env.KEYS_KV.get(`cd:${h}`)) || 0);
      return json({ ok: true, retry: Math.max(0, cd - Date.now()) });
    }

    if (path === "/free/issue" && request.method === "POST") {
      if ((request.headers.get("x-app") || "") !== APP_SECRET) return json({ ok: false, reason: "app" }, 401);
      const body = await request.json().catch(() => ({}));
      const hwid = (body.hwid || "").trim();
      const hours = Number(body.hours);
      if (!hwid) return json({ ok: false, reason: "hwid" }, 400);
      if (!HOURS[hours]) return json({ ok: false, reason: "hours" }, 400);

      const cd = Number((await env.KEYS_KV.get(`cd:${hwid}`)) || 0);
      if (cd > Date.now()) return json({ ok: false, reason: "cooldown", retry: cd - Date.now() }, 429);

      const key = await createKey(env, { dur: hours * 3600000, hours, free: true, hwid }, 0);
      await env.KEYS_KV.put(`cd:${hwid}`, String(Date.now() + HOURS[hours] * 3600000));
      return json({ ok: true, key, hours });
    }

    if (path.startsWith("/foto/")) {
      const name = path.slice(6);
      if (!env.PKG) return json({ ok: false, reason: "sin binding" }, 404);
      const obj = await env.PKG.get(name);
      if (!obj) return json({ ok: false, reason: "missing" }, 404);
      return new Response(obj.body, {
        headers: { "content-type": "image/jpeg", "cache-control": "public, max-age=3600" }
      });
    }

    if (path.startsWith("/video/")) {
      const name = path.slice(7);
      if (!env.PKG) return json({ ok: false, reason: "sin binding" }, 404);
      const head = await env.PKG.head(name);
      if (!head) return json({ ok: false, reason: "missing" }, 404);
      const size = head.size;
      const tipo = name.endsWith(".mp4")
        ? "video/mp4"
        : name.endsWith(".mov")
        ? "video/quicktime"
        : "application/octet-stream";
      const range = request.headers.get("range");
      if (range) {
        const m = /bytes=(\d*)-(\d*)/.exec(range) || [];
        const ini = m[1] ? parseInt(m[1], 10) : 0;
        const fin = m[2] ? Math.min(parseInt(m[2], 10), size - 1) : size - 1;
        const obj = await env.PKG.get(name, { range: { offset: ini, length: fin - ini + 1 } });
        if (!obj) return json({ ok: false, reason: "missing" }, 404);
        return new Response(obj.body, {
          status: 206,
          headers: {
            "content-type": tipo,
            "content-range": `bytes ${ini}-${fin}/${size}`,
            "content-length": String(fin - ini + 1),
            "accept-ranges": "bytes",
            "cache-control": "public, max-age=86400"
          }
        });
      }
      const obj = await env.PKG.get(name);
      if (!obj) return json({ ok: false, reason: "missing" }, 404);
      return new Response(obj.body, {
        headers: {
          "content-type": tipo,
          "content-length": String(size),
          "accept-ranges": "bytes",
          "cache-control": "public, max-age=86400"
        }
      });
    }

    if (path === "/catalog") {
      const tier = url.searchParams.get("tier") === "free" ? "free" : "paid";
      const p = await pkgNames(env, tier === "free" ? "free/" : "");
      return json({ ok: true, packs: p.names, err: p.err, tier });
    }

    if (path.startsWith("/pkg/")) {
      const name = path.slice(5);
      const h = request.headers.get("h") || url.searchParams.get("h") || "";
      const t = request.headers.get("t") || url.searchParams.get("t") || "";
      const idx = Math.max(0, Number(url.searchParams.get("i") || 0));
      if (!h) return json({ ok: false, reason: "hwid" }, 401);

      const info = await tokenInfo(env, t, h);
      const valido = !!info;
      if (!valido && idx > 0) return new Response(null, { status: 204 });

      const esGratis = valido && FREE_RE.test(String(info.key || "").toUpperCase());
      const raw = await pkgGet(env, name, esGratis ? "free/" : "");
      if (!raw) return json({ ok: false, reason: "missing" }, 404);

      const total = raw.byteLength;
      const PARTES = 4;
      const cs = Math.ceil(total / PARTES);

      let cuerpo;
      if (valido) {
        cuerpo = raw.slice(idx * cs, Math.min((idx + 1) * cs, total));
      } else {
        const bytes = new Uint8Array(raw.slice(0, cs));
        for (let i = 512; i < Math.min(768, bytes.length); i++) bytes[i] = 0;
        cuerpo = bytes.buffer;
      }

      const sha = [...new Uint8Array(await crypto.subtle.digest("SHA-256", raw))]
        .map((b) => b.toString(16).padStart(2, "0"))
        .join("");

      return new Response(cuerpo, {
        headers: {
          "content-type": "application/octet-stream",
          "cache-control": "no-store",
          "x-parts": String(PARTES),
          "x-size": String(total),
          "x-sha": sha,
          "x-poison": valido ? "0" : "1"
        }
      });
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
