// VEEX gate — sesión firmada + entrega de parches por token
// El worker viejo (veeex-keys) sigue siendo el dueño de las keys y del bot.

const OLD = "https://veeex-keys.lyvstoremxweb.workers.dev";
const RAW =
  "https://raw.githubusercontent.com/lyvstoremx/VEEX-0.1/main/ThreeOneOSSix/Resources/Patches";

const APP_SECRET = "VEEX-APP-K3X9";
const GATE_SECRET = "veeex-gate-2026-lyvstoremx-9f3a";
const TTL = 60 * 60 * 24;
const MASTER = "LEVIADMIN2004";

const AIMS = [
  "aim_head", "aim_drag", "aim_cuello", "aim_pecho",
  "aim_head_antena", "aim_drag_antena", "aim_cuello_antena", "aim_pecho_antena"
];

const PACKS = {
  free: ["aim_head", "holo_armas_verde", "holo_pj_verde"],
  basic: [
    "aim_head", "aim_pecho", "aim_head_antena", "aim_pecho_antena",
    "holo_armas_amarillo", "holo_armas_azul", "holo_armas_rosa",
    "holo_pj_amarillo", "holo_pj_azul", "holo_pj_rosa"
  ],
  premium: [
    ...AIMS,
    "holo_armas_negro", "holo_armas_robo_rojo", "holo_armas_robo_azul",
    "holo_armas_x_cian", "holo_armas_x_rosamorado",
    "holo_pj_negro", "holo_pj_rojo", "holo_pj_robo_azul",
    "holo_pj_x_cian", "holo_pj_x_rosamorado"
  ]
};

const ALL = [...new Set(Object.values(PACKS).flat())];

const enc = new TextEncoder();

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

async function key() {
  return crypto.subtle.importKey(
    "raw", enc.encode(GATE_SECRET), { name: "HMAC", hash: "SHA-256" }, false, ["sign", "verify"]
  );
}

async function sign(payload) {
  const data = enc.encode(JSON.stringify(payload));
  const sig = await crypto.subtle.sign("HMAC", await key(), data);
  return `${b64url(data)}.${b64url(sig)}`;
}

async function verify(token) {
  if (!token || !token.includes(".")) return null;
  const [body, sig] = token.split(".");
  try {
    const ok = await crypto.subtle.verify("HMAC", await key(), unb64url(sig), unb64url(body));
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

function tierOf(k) {
  const v = (k || "").trim().toUpperCase();
  if (v === MASTER) return "master";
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
  const secret = env.ADMIN || "";
  if (!given || !secret || given.length !== secret.length) return false;
  let diff = 0;
  for (let i = 0; i < secret.length; i++) diff |= given.charCodeAt(i) ^ secret.charCodeAt(i);
  return diff === 0;
}

async function store(env, name) {
  const cached = await env.PACKS_KV.get(name, "arrayBuffer");
  if (cached) return cached;
  const res = await fetch(`${RAW}/${name}.3106`);
  if (!res.ok) return null;
  return res.arrayBuffer();
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname;

    if (path === "/health") return json({ ok: true });

    if (path === "/state") {
      const res = await fetch(`${OLD}/state`, {
        headers: {
          "x-app-version": request.headers.get("x-app-version") || "5",
          "cache-control": "no-store"
        }
      });
      return new Response(res.body, {
        status: res.status,
        headers: { "content-type": "application/json", "cache-control": "no-store" }
      });
    }

    if (path === "/admin/import") {
      if (!adminOk(url, env)) return json({ ok: false, reason: "auth" }, 401);
      const done = [];
      const failed = [];
      for (const name of ALL) {
        try {
          const res = await fetch(`${RAW}/${name}.3106`);
          if (!res.ok) { failed.push(name); continue; }
          const buf = await res.arrayBuffer();
          await env.PACKS_KV.put(name, buf);
          done.push(name);
        } catch {
          failed.push(name);
        }
      }
      return json({ ok: true, imported: done.length, failed });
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

    if (path === "/catalog") {
      const payload = await verify(url.searchParams.get("t"));
      if (!payload) return json({ ok: false, reason: "session" }, 401);
      const list = payload.tier === "master" ? ALL : PACKS[payload.tier] || [];
      return json({ ok: true, tier: payload.tier, packages: list });
    }

    if (path === "/session" && request.method === "POST") {
      let body = {};
      try { body = await request.json(); } catch { return json({ ok: false, reason: "body" }, 400); }

      const key = (body.key || "").trim().toUpperCase();
      const hwid = (body.hwid || "").trim();
      let tier = (body.tier || "").toLowerCase();

      if (!hwid) return json({ ok: false, reason: "hwid" }, 400);
      if (!PACKS[tier]) return json({ ok: false, reason: "tier" }, 400);

      if (tier !== "free") {
        const declared = tierOf(key);
        if (!declared) return json({ ok: false, reason: "unknown" }, 401);
        if (declared !== "master" && declared !== tier) return json({ ok: false, reason: "tier_mismatch" }, 403);

        if (declared !== "master") {
          const res = await fetch(`${OLD}/validate`, {
            method: "POST",
            headers: {
              "content-type": "application/json",
              "x-app-secret": APP_SECRET,
              "x-app-version": "5"
            },
            body: JSON.stringify({ key, hwid })
          });
          const out = await res.json().catch(() => ({}));
          if (res.status !== 200 || out.ok !== true) {
            return json({ ok: false, reason: out.reason || "unknown" }, 401);
          }
        }
        tier = declared;
      }

      const exp = Math.floor(Date.now() / 1000) + TTL;
      const token = await sign({ tier, hwid, exp });
      return json({ ok: true, token, tier, exp });
    }

    if (path.startsWith("/pkg/")) {
      const name = path.slice(5).replace(/\.3106$/, "");
      if (!/^[a-z0-9_]+$/.test(name)) return json({ ok: false, reason: "name" }, 400);

      const payload = await verify(url.searchParams.get("t"));
      if (!payload) return json({ ok: false, reason: "session" }, 401);

      const hwid = url.searchParams.get("h");
      if (hwid && hwid !== payload.hwid) return json({ ok: false, reason: "device" }, 403);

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
