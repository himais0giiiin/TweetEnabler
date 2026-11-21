import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import { test, mock } from "node:test";
import worker from "./worker.mjs";

test("OAuth pairing, account binding, a reply, duplicate suppression, and X rejection", async t => {
  const db = new DatabaseSync(":memory:");
  db.exec(readFileSync(new URL("./schema.sql", import.meta.url), "utf8"));
  const env = {
    RELAY_ORIGIN: "https://relay.example.test",
    X_CLIENT_ID: "client", X_CLIENT_SECRET: "test",
    RELAY_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64url"),
    ALLOWED_X_USER_IDS: "42",
    DB: { prepare(sql) {
      return { bind(...values) {
        const stmt = db.prepare(sql);
        return {
          first: async () => stmt.get(...values) ?? null,
          run: async () => ({ meta: { changes: stmt.run(...values).changes } })
        };
      } };
    } }
  };
  t.after(() => { db.close(); mock.restoreAll(); });
  let publishCount = 0;
  let refreshCount = 0;
  mock.method(globalThis, "fetch", async (url, options) => {
    if (url.endsWith("/oauth2/token")) {
      if (options.body.get("grant_type") === "authorization_code") {
        assert.equal(options.body.get("code"), "fixture-code");
        const challenge = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(options.body.get("code_verifier")));
        assert.equal(Buffer.from(challenge).toString("base64url"), auth.searchParams.get("code_challenge"));
      } else {
        assert.equal(options.body.get("grant_type"), "refresh_token");
        assert.equal(options.body.get("refresh_token"), "fixture-refresh");
        refreshCount++;
      }
      return Response.json({ access_token: "fixture-access", refresh_token: "fixture-refresh", token_type: "bearer", expires_in: 7200 });
    }
    assert.equal(options.headers.Authorization, "Bearer fixture-access");
    if (url.includes("/users/me")) return Response.json({ data: { id: "42", username: "tester", name: "Test" } });
    assert.equal(url, "https://api.x.com/2/tweets");
    publishCount++;
    const body = JSON.parse(options.body);
    return body.reply.in_reply_to_tweet_id === "92"
      ? Response.json({ detail: "Forbidden" }, { status: 403 })
      : Response.json({ data: { id: "93", text: body.text } }, { status: 201 });
  });

  const call = (path, init) => worker.fetch(new Request(env.RELAY_ORIGIN + path, init), env);
  const connect = await call("/connect");
  assert.equal(connect.status, 303);
  const auth = new URL(connect.headers.get("Location"));
  assert.equal(auth.origin, "https://x.com");
  const cookie = connect.headers.get("Set-Cookie").split(";")[0];
  const callback = "?code=fixture-code&state=";
  assert.equal((await call("/callback" + callback + "bad", { headers: { Cookie: cookie } })).status, 400);
  const paired = await call("/callback" + callback + auth.searchParams.get("state"), { headers: { Cookie: cookie } });
  assert.equal(paired.status, 200);
  const key = (await paired.text()).match(/value="([A-Za-z0-9_-]{43})"/)[1];
  const stored = db.prepare("SELECT * FROM sessions").get();
  assert.notEqual(stored.relay_hash, key);
  assert.ok(!stored.credentials.includes("fixture-"));

  const reply = (parent, account = "42", token = key) => call("/reply", {
    method: "POST",
    headers: { Authorization: "Bearer " + token, "Content-Type": "application/json" },
    body: JSON.stringify({ parent_id: parent, account_id: account, text: "Test", exclude_reply_user_ids: ["21"] })
  });
  assert.equal((await reply("91", "42", "x".repeat(43))).status, 401);
  assert.equal((await reply("91", "41")).status, 403);
  assert.equal(publishCount, 0);
  db.exec("UPDATE sessions SET expires=0");
  const created = await reply("91");
  assert.equal(created.status, 201);
  assert.equal((await created.json()).id, "93");
  assert.equal((await reply("91")).status, 200);
  assert.equal(publishCount, 1);
  assert.equal(refreshCount, 1);
  const rejected = await reply("92");
  assert.equal(rejected.status, 403);
  assert.equal((await rejected.json()).error, "x_rejected_reply");
});
