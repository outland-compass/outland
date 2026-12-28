import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { randomUUID } from "node:crypto";
const cli = (cmd, args, input) =>
  execFileSync(cmd, args, { encoding: "utf8", input });
const env = JSON.parse(cli("supabase", ["status", "-o", "json"]));
const origin = "http://127.0.0.1:54321";
assert.equal(env.API_URL, origin);
assert.ok(env.SERVICE_ROLE_KEY && env.PUBLISHABLE_KEY);
const sql = (input) =>
  cli(
    "docker",
    [
      "exec",
      "-i",
      "supabase_db_outland",
      "psql",
      "-X",
      "-U",
      "postgres",
      "-d",
      "postgres",
      "-At",
      "-v",
      "ON_ERROR_STOP=1",
    ],
    input,
  ).trim();
const api = async (
  path,
  body,
  key = env.PUBLISHABLE_KEY,
  token,
  deny = false,
) => {
  const r = await fetch(origin + path, {
    method: "POST",
    redirect: "error",
    headers: {
      apikey: key,
      "Content-Type": "application/json",
      ...(token ? { Authorization: "Bearer " + token } : {}),
    },
    body: JSON.stringify(body),
  });
  if (deny) {
    assert.ok([401, 403].includes(r.status), "expected access denial");
    return;
  }
  if (!r.ok) {
    const code = (await r.json()).code;
    throw Error(
      path + " status " + r.status + " code " + String(code).slice(0, 12),
    );
  }
  if (r.status !== 204) return r.json();
};
const login = async (creds) =>
  (await api("/auth/v1/token?grant_type=password", creds)).access_token;
const create = async () => {
  const creds = {
    email: randomUUID() + "@example.com",
    password: randomUUID(),
  };
  const user = await api(
    "/auth/v1/admin/users",
    { ...creds, email_confirm: true },
    env.SERVICE_ROLE_KEY,
    env.SERVICE_ROLE_KEY,
  );
  assert.match(user.id, /^[0-9a-f-]{36}$/);
  return { creds, id: user.id };
};
const rpc = (token, payload, deny) =>
  api(
    "/rest/v1/rpc/growth_crm_v1",
    { payload },
    env.PUBLISHABLE_KEY,
    token,
    deny,
  );
const a = await create(),
  b = await create();
const desktop = await login(a.creds),
  mobile = await login(a.creds),
  outsider = await login(b.creds);
assert.ok(desktop && mobile && outsider);
assert.notEqual(desktop, mobile);
console.log("PASS local Auth, separate sign-ins");
console.log(
  "Founder registry from baseline:",
  sql("select to_regclass('olympus.founder') is not null"),
);
sql(`create schema if not exists olympus;
create table if not exists olympus.founder(id uuid primary key);
insert into olympus.founder(id) values ('${a.id}') on conflict do nothing;
delete from shared.user_roles where user_id in ('${a.id}','${b.id}');
insert into shared.user_roles(user_id,role) values ('${b.id}','OWNER');
insert into geo.countries(code,name) values ('IT','Italy') on conflict do nothing;
insert into geo.cities(slug,country_code,name,timezone,default_locale) values ('rome','IT','Rome','Europe/Rome','it') on conflict do nothing;`);
for (const key of [undefined, outsider, desktop])
  await rpc(key, { op: "read" }, true);
console.log(
  "PASS anonymous, non-founder owner and founder without OWNER denied",
);
sql(`insert into shared.user_roles(user_id,role) values ('${a.id}','OWNER');`);
const { version } = await rpc(desktop, { op: "check" });
const row = {
  id: "RM001",
  email: "fixture@example.invalid",
  name: "Fixture",
  rank: "P1",
  lang: "IT",
};
await rpc(desktop, {
  op: "insert",
  version,
  city: "rome",
  row,
  detail: "Synthetic test",
});
const snapshot = await rpc(mobile, { op: "read" });
assert.equal(snapshot.rows[0].name, row.name);
await rpc(mobile, {
  op: "update",
  version: snapshot.version,
  row: { ...row, edit: { stage: "Meeting", permission: "Stop" } },
  detail: "Phone",
});
const result = await rpc(desktop, { op: "read" });
assert.equal(result.rows[0].edit.permission, "Stop");
assert.equal(result.historyLog[0].text, "Phone");
console.log("PASS shared data in both directions through PostgREST");
await api("/auth/v1/logout?scope=local", {}, env.PUBLISHABLE_KEY, mobile);
await rpc(desktop, { op: "check" });
sql(`delete from shared.user_roles where user_id='${a.id}';`);
await rpc(desktop, { op: "read" }, true);
console.log("PASS scoped logout and immediate role revocation");
