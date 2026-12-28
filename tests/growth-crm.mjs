import { PGlite } from "@electric-sql/pglite";
import { readFileSync } from "node:fs";
import { randomUUID } from "node:crypto";

import assert from "node:assert/strict";
const db = new PGlite();
const founder = randomUUID(),
  other = randomUUID();
await db.exec(`create role anon;create role authenticated;create schema auth;create schema shared;create schema olympus;create schema geo;
create table auth.users(id uuid primary key);create table olympus.founder(id uuid primary key);create type public.app_role as enum ('OWNER','ADMIN');create table shared.user_roles(user_id uuid,role public.app_role);create table geo.cities(id uuid primary key,slug text unique);
insert into geo.cities values(gen_random_uuid(),'rome');insert into auth.users values('${founder}'),('${other}');insert into olympus.founder values('${founder}'); insert into shared.user_roles values ('${founder}','OWNER'),('${other}','OWNER');
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
create function public.has_app_role(allowed public.app_role[]) returns boolean language sql stable security definer set search_path='' as $$select exists(select 1 from shared.user_roles ur where ur.user_id=(select auth.uid()) and ur.role=any(allowed))$$;`);
const sql = readFileSync(
  new URL(
    "../supabase/migrations/20261228235000_growth_crm.sql",
    import.meta.url,
  ),
  "utf8",
);
await db.exec(sql.replace(/commit;\s*$/, "rollback;"));
assert.equal(
  (await db.query("select to_regnamespace('growth') is null as clean")).rows[0]
    .clean,
  true,
);
await db.exec(sql);
async function rpc(payload, actor = founder, role = "authenticated") {
  return db.transaction(async (tx) => {
    await tx.exec(`set local role ${role}`);
    await tx.query("select set_config('request.jwt.claim.sub',$1,true)", [
      actor,
    ]);
    return (
      await tx.query("select public.growth_crm_v1($1::jsonb) data", [
        JSON.stringify(payload),
      ])
    ).rows[0].data;
  });
}
await assert.rejects(rpc({ op: "read" }, other), { code: "42501" });
await assert.rejects(rpc({ op: "read" }, founder, "anon"), { code: "42501" });
await db.exec("delete from shared.user_roles");
await assert.rejects(rpc({ op: "read" }), { code: "42501" });
await db.exec(`insert into shared.user_roles values ('${founder}','OWNER')`);

const row = {
  name: "Example",
  id: "RM001",
  email: "test@example.invalid",
  rank: "P1",
  lang: "IT",
};
const first = { op: "insert", version: 0, city: "rome", row, detail: "Test" };
let { version } = await rpc(first);
await assert.rejects(
  rpc({
    ...first,
    version,
    row: { ...row, id: "RM002", email: "TEST@example.invalid" },
  }),
  { code: "23505" },
);
const edit = {
  op: "update",
  row: { ...row, edit: { stage: "Qualified", permission: "Stop" } },
  version,
  detail: "Stop",
};
await assert.rejects(rpc({ ...edit, detail: "" }));
assert.equal((await rpc({ op: "check" })).version, version);
const settled = await Promise.allSettled([rpc(edit), rpc(edit)]);
assert.equal(
  settled.filter((v) => v.status === "rejected" && v.reason.code === "PT409")
    .length,
  1,
);
version = (await rpc({ op: "check" })).version;
await rpc({
  ...edit,
  version,
  row: {
    ...row,
    edit: { stage: "Meeting", permission: "Unknown", next: "call" },
  },
});
const out = await rpc({ op: "read" });
assert.equal(out.rows.length, 1);
assert.equal(out.rows[0].edit.permission, "Stop");
assert.equal(out.rows[0].edit.next, "");
assert.equal(out.historyLog.length, 3);
await assert.rejects(
  db.exec("set role authenticated; select * from growth.contacts"),
  { code: "42501" },
);
await db.close();
console.log("Growth isolation, rollback, concurrency and stop tests passed");
