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

await db.exec(sql);
const migration=readFileSync(new URL('../supabase/migrations/20261229211000_growth_replies.sql',import.meta.url),'utf8');
await db.exec(migration.replace(/commit;\s*$/, 'rollback;'));
assert.equal((await db.query("select to_regprocedure('public.growth_replies_v1(jsonb)') as f")).rows[0].f,null);
await db.exec(`create schema vault; create table vault.decrypted_secrets(name text,decrypted_secret text);
insert into vault.decrypted_secrets values ('growth_monitor_sha256',encode(sha256(convert_to(repeat('a',64),'UTF8')),'hex'));
insert into growth.contacts(id,city_id,email,profile,workflow)
select x,id,x||'@example.org','{"EN":["hello","body"]}','{"permission":"Unknown","stage":"Research"}'
from geo.cities cross join unnest(array['a','b','c']) x;
insert into growth.crm_activities(contact_id,actor_id,detail) values
('a','${founder}','Sent via Gmail • a@example.org'),('b','${founder}','Submitted via web form • https://www.example.org/contact');`);
await db.exec(migration);
const call=(payload,key='a'.repeat(64))=>db.transaction(async tx=>{
 await tx.exec('set local role anon');
 await tx.query("select set_config('request.headers',$1,true)",[JSON.stringify({'x-growth-monitor':key})]);
 return (await tx.query("select public.growth_replies_v1($1) as result",[JSON.stringify(payload)])).rows[0].result;
});
await assert.rejects(call({op:'list'},'x'),{code:'42501'});
assert.equal((await call({op:'list'})).length,2);
const event={op:'record',kind:'Interested',id:'a',address:'a@example.org',message:'abcdef012345'};
await assert.rejects(call({...event,id:'c',address:'c@example.org'}),{code:'42501'});
await assert.rejects(call({...event,kind:'Recorded'}),{code:'22023'});
assert.deepEqual(await Promise.all([call(event),call(event)]),[{notify:true},{notify:false}]);
assert.equal((await call({...event,message:'bbbbbbbb'})).notify,false);
await call({...event,id:'b',address:'b@example.org',kind:'Stop',message:'eeeeeeee'});
assert.equal((await call({op:'list'})).length,1);
assert.equal((await call({...event,id:'b',address:'b@example.org',message:'11111111'})).notify,false);
assert.deepEqual((await db.query('select workflow from growth.contacts order by id')).rows[0].workflow,{stage:'Interested',permission:'Unknown'});
assert.equal((await db.query('select count(*)::int as n from growth.crm_activities')).rows[0].n,5);
await db.close();
console.log('PASS isolation, opt-out, idempotency, version, rollback');
