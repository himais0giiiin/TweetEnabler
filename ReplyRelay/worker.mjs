const TOKEN_URL = "https://api.x.com/2/oauth2/token";
const encoder = new TextEncoder();
const decoder = new TextDecoder();
const id = /^\d{1,20}$/;
const pairingKey = /^[A-Za-z0-9_-]{43}$/;
const scopes = "tweet.read tweet.write users.read offline.access";

function base64url(bytes) {
  return btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
}

function fromBase64url(value) {
  return Uint8Array.from(atob(value.replaceAll("-", "+").replaceAll("_", "/")), c => c.charCodeAt(0));
}

function randomKey() {
  return base64url(crypto.getRandomValues(new Uint8Array(32)));
}

async function digest(value) {
  return base64url(new Uint8Array(await crypto.subtle.digest("SHA-256", encoder.encode(value))));
}

async function seal(env, data, purpose) {
  const key = await crypto.subtle.importKey("raw", fromBase64url(env.RELAY_ENCRYPTION_KEY), "AES-GCM", false, ["encrypt"]);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const bytes = await crypto.subtle.encrypt({ name: "AES-GCM", iv, additionalData: encoder.encode(purpose) }, key, encoder.encode(JSON.stringify(data)));
  return base64url(iv) + "." + base64url(new Uint8Array(bytes));
}

async function unseal(env, value, purpose) {
  const [iv, bytes] = value.split(".");
  const key = await crypto.subtle.importKey("raw", fromBase64url(env.RELAY_ENCRYPTION_KEY), "AES-GCM", false, ["decrypt"]);
  const clear = await crypto.subtle.decrypt({ name: "AES-GCM", iv: fromBase64url(iv), additionalData: encoder.encode(purpose) }, key, fromBase64url(bytes));
  return JSON.parse(decoder.decode(clear));
}

function headers(extra = {}) {
  return { "Cache-Control": "no-store", "Referrer-Policy": "no-referrer", "X-Content-Type-Options": "nosniff", ...extra };
}

function json(value, status = 200) {
  return Response.json(value, { status, headers: headers() });
}

function failure(code, status) {
  return json({ error: code }, status);
}

const now = () => Math.floor(Date.now() / 1000);
const cookie = (value, ttl) => `__Host-te_oauth=${value}; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=${ttl}`;

async function begin(env) {
  const state = randomKey();
  const verifier = randomKey();
  const url = new URL("https://x.com/i/oauth2/authorize");
  url.search = new URLSearchParams({
    response_type: "code", client_id: env.X_CLIENT_ID, redirect_uri: env.RELAY_ORIGIN + "/callback",
    scope: scopes, state, code_challenge: await digest(verifier), code_challenge_method: "S256"
  });
  const pending = await seal(env, { state, verifier, expires: now() + 600 }, "pairing");
  return new Response(null, { status: 303, headers: headers({ Location: url.href, "Set-Cookie": cookie(pending, 600) }) });
}

async function exchange(env, parameters) {
  const authorization = btoa(env.X_CLIENT_ID + ":" + env.X_CLIENT_SECRET);
  const response = await fetch(TOKEN_URL, {
    method: "POST", redirect: "error", signal: AbortSignal.timeout(12000),
    headers: { Authorization: "Basic " + authorization },
    body: new URLSearchParams(parameters)
  });
  if (!response.ok) return null;
  const token = await response.json();
  if (typeof token.access_token !== "string" || !/^bearer$/i.test(token.token_type)
      || typeof token.refresh_token !== "string" || !Number.isFinite(token.expires_in)
      || token.expires_in <= 0) return null;
  return token;
}

async function complete(request, env, url) {
  const pendingCookie = request.headers.get("Cookie")?.match(/(?:^|;\s*)__Host-te_oauth=([A-Za-z0-9_.-]+)/)?.[1];
  const code = url.searchParams.get("code");
  if (!pendingCookie || !code || code.length > 4096) return failure("pairing_failed", 400);
  let pending;
  try { pending = await unseal(env, pendingCookie, "pairing"); } catch { return failure("pairing_failed", 400); }
  if (pending.expires <= now() || pending.state !== url.searchParams.get("state"))
    return failure("pairing_failed", 400);
  const token = await exchange(env, {
    grant_type: "authorization_code", code, code_verifier: pending.verifier, redirect_uri: env.RELAY_ORIGIN + "/callback"
  });
  if (!token) return failure("pairing_failed", 401);

  const me = await fetch("https://api.x.com/2/users/me?user.fields=profile_image_url", {
    redirect: "error", signal: AbortSignal.timeout(12000),
    headers: { Authorization: "Bearer " + token.access_token }
  });
  if (!me.ok) return failure("profile_unavailable", 502);
  const { data: profile } = await me.json();
  if (!profile || !id.test(profile.id ?? "") || !/^[A-Za-z0-9_]{1,15}$/.test(profile.username ?? "")
      || !(env.ALLOWED_X_USER_IDS ?? "").split(",").map(s => s.trim()).includes(profile.id))
    return failure("account_not_enabled", 403);

  const key = randomKey();
  const keyHash = await digest(key);
  const credentials = await seal(env, { access: token.access_token, refresh: token.refresh_token }, keyHash);
  await env.DB.prepare(`
    INSERT INTO sessions (user_id, relay_hash, credentials, profile, expires)
    VALUES (?, ?, ?, ?, ?)
    ON CONFLICT (user_id) DO UPDATE SET relay_hash=excluded.relay_hash,
      credentials=excluded.credentials, profile=excluded.profile, expires=excluded.expires, refresh_lock=0
  `).bind(profile.id, keyHash, credentials, JSON.stringify(profile), now() + token.expires_in).run();
  return new Response(
    `<meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>TweetEnabler</title>
    <h1>TweetEnabler</h1><p>連携先 @${profile.username}</p>
    <label for="key">iPodの返信中継設定に入力するキー</label><br>
    <input id="key" type="text" value="${key}" readonly size="44" autocomplete="off">`,
    { headers: headers({
      "Content-Type": "text/html;charset=utf-8", "Set-Cookie": cookie("", 0),
      "Content-Security-Policy": "default-src 'none'; frame-ancestors 'none'; base-uri 'none'"
    }) }
  );
}

async function credentialsFor(env, session) {
  const { relay_hash: hash } = session;
  const cached = await unseal(env, session.credentials, hash);
  if (session.expires > now() + 30) return cached;
  const claim = await env.DB.prepare(
    "UPDATE sessions SET refresh_lock=? WHERE relay_hash=? AND expires<=? AND refresh_lock<? RETURNING relay_hash"
  ).bind(now() + 30, hash, now() + 30, now()).first();
  if (!claim) return null;
  try {
    const old = await env.DB.prepare("SELECT credentials FROM sessions WHERE relay_hash=?").bind(hash).first();
    if (!old) return null;
    const current = await unseal(env, old.credentials, hash);
    const token = await exchange(env, { grant_type: "refresh_token", refresh_token: current.refresh });
    if (!token) return null;
    const updated = { access: token.access_token, refresh: token.refresh_token };
    const stored = await seal(env, updated, hash);
    const write = await env.DB.prepare("UPDATE sessions SET credentials=?, expires=? WHERE relay_hash=?")
      .bind(stored, now() + token.expires_in, hash).run();
    return write.meta.changes === 1 ? updated : null;
  } finally {
    await env.DB.prepare("UPDATE sessions SET refresh_lock=0 WHERE relay_hash=?").bind(hash).run();
  }
}

async function readReply(request) {
  if (!request.headers.get("Content-Type")?.toLowerCase().startsWith("application/json") || !request.body) return null;
  const reader = request.body.getReader();
  const buffer = new Uint8Array(8192);
  let length = 0;
  for (;;) {
    const { value, done } = await reader.read();
    if (done) break;
    if (length + value.length > buffer.length) { await reader.cancel(); return null; }
    buffer.set(value, length);
    length += value.length;
  }
  try { return JSON.parse(decoder.decode(buffer.subarray(0, length))); } catch { return null; }
}

async function sendReply(request, env) {
  const bearer = request.headers.get("Authorization")?.match(/^Bearer ([A-Za-z0-9_-]{43})$/)?.[1];
  if (!bearer || !pairingKey.test(bearer)) return failure("pairing_required", 401);
  const hash = await digest(bearer);
  const session = await env.DB.prepare("SELECT * FROM sessions WHERE relay_hash=?").bind(hash).first();
  if (!session || !(env.ALLOWED_X_USER_IDS ?? "").split(",").map(s => s.trim()).includes(session.user_id))
    return failure("pairing_required", 401);
  const body = await readReply(request);
  if (!body || typeof body.parent_id !== "string" || !id.test(body.parent_id)
      || typeof body.text !== "string" || !body.text.trim() || [...body.text].length > 280)
    return failure("invalid_reply", 400);
  if (body.account_id !== session.user_id) return failure("account_mismatch", 403);
  const excluded = body.exclude_reply_user_ids ?? [];
  if (!Array.isArray(excluded) || excluded.length > 50 || !excluded.every(v => typeof v === "string" && id.test(v)))
    return failure("invalid_reply", 400);

  const credential = await credentialsFor(env, session);
  if (!credential) return failure("authorization_unavailable", 409);

  const attempt = await digest(JSON.stringify([session.user_id, body.parent_id, body.text, excluded]));
  await env.DB.prepare("DELETE FROM reply_attempts WHERE expires < ?").bind(now()).run();
  const claim = await env.DB.prepare("INSERT INTO reply_attempts (id, expires) VALUES (?, ?) ON CONFLICT DO NOTHING RETURNING id")
    .bind(attempt, now() + 300).first();
  const profile = JSON.parse(session.profile);
  if (!claim) {
    const prior = await env.DB.prepare("SELECT post_id FROM reply_attempts WHERE id=?").bind(attempt).first();
    return prior?.post_id ? json({ id: prior.post_id, user: profile }) : failure("delivery_unconfirmed", 409);
  }

  const response = await fetch("https://api.x.com/2/tweets", {
    method: "POST", redirect: "error", signal: AbortSignal.timeout(12000),
    headers: { Authorization: "Bearer " + credential.access, "Content-Type": "application/json" },
    body: JSON.stringify({ text: body.text, reply: {
      in_reply_to_tweet_id: body.parent_id, ...(excluded.length ? { exclude_reply_user_ids: excluded } : {})
    } })
  });
  if (!response.ok) {
    if (response.status < 500) await env.DB.prepare("DELETE FROM reply_attempts WHERE id=?").bind(attempt).run();
    return response.status >= 500 ? failure("delivery_unconfirmed", 502)
      : failure("x_rejected_reply", response.status);
  }
  const { data } = await response.json();
  if (typeof data?.id !== "string" || !id.test(data.id)) return failure("delivery_unconfirmed", 502);
  await env.DB.prepare("UPDATE reply_attempts SET post_id=? WHERE id=?").bind(data.id, attempt).run();
  return json({ id: data.id, user: profile }, 201);
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.origin !== env.RELAY_ORIGIN) return failure("wrong_origin", 404);
    try {
      if (request.method === "GET" && url.pathname === "/health") return json({ ok: true });
      if (!env.X_CLIENT_ID || !env.X_CLIENT_SECRET || !env.RELAY_ENCRYPTION_KEY || !env.ALLOWED_X_USER_IDS)
        return failure("relay_not_configured", 503);
      if (request.method === "GET" && url.pathname === "/connect") return await begin(env);
      if (request.method === "GET" && url.pathname === "/callback") return await complete(request, env, url);
      if (request.method === "POST" && url.pathname === "/reply") return await sendReply(request, env);
      return failure("not_found", 404);
    } catch {
      return failure(url.pathname === "/reply" ? "delivery_unconfirmed" : "relay_unavailable", 502);
    }
  }
};
