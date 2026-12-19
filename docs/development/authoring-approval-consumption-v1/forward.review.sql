-- REVIEW PROPOSAL ONLY: no production execution or migration-ledger change.
-- Trusted server verifies Ed25519, audience, capability, operation digest and
-- engine hashes BEFORE invoking this service-only transactional boundary.
CREATE TABLE canon.authoring_approval_receipts (
  approval_id uuid PRIMARY KEY,
  claims_digest text NOT NULL CHECK (claims_digest ~ '^[0-9a-f]{64}$'),
  document_digest text NOT NULL CHECK (document_digest ~ '^[0-9a-f]{64}$'),
  actor_id uuid NOT NULL,
  requester_id text NOT NULL,
  draft_id uuid NOT NULL,
  release_id uuid NOT NULL,
  revision integer NOT NULL CHECK (revision > 0),
  operation text NOT NULL CHECK (operation IN ('commit_quest_copy','commit_quest_structure','rollback_quest_structure')),
  base_hash text NOT NULL CHECK (base_hash ~ '^[0-9a-f]{64}$'),
  result_hash text NOT NULL CHECK (result_hash ~ '^[0-9a-f]{64}$'),
  expires_at timestamptz NOT NULL,
  consumed_at timestamptz NOT NULL CHECK (consumed_at < expires_at)
);
ALTER TABLE canon.authoring_approval_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE canon.authoring_approval_receipts FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.sideworld_private_authoring_approved_save_v1(p_claims jsonb, p_document jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $fn$
DECLARE
  p jsonb; sc jsonb; k text; nonce uuid; actor uuid; draft_id uuid; release_id uuid;
  rev integer; issued bigint; expires bigint; at_time timestamptz;
  cd text; dd text; scope_ids jsonb; scope_slugs jsonb; result jsonb;
  rec canon.authoring_approval_receipts; r canon.quest_releases; d canon.quest_drafts;
BEGIN
  IF jsonb_typeof(p_claims) IS DISTINCT FROM 'object'
     OR pg_column_size(p_claims)>16384
     OR NOT (p_claims ?& ARRAY['proposal','approvalId','keyId','issuedAt','expiresAt'])
     OR p_claims - ARRAY['proposal','approvalId','keyId','issuedAt','expiresAt'] <> '{}'::jsonb
     OR jsonb_typeof(p_document) IS DISTINCT FROM 'object'
     OR pg_column_size(p_document)>250000
     OR p_document->>'contractVersion' IS DISTINCT FROM '1'
     OR p_document->>'screenModelVersion' IS DISTINCT FROM '1'
  THEN RETURN jsonb_build_object('kind','invalid'); END IF;
  p:=p_claims->'proposal'; sc:=p->'scope';
  IF jsonb_typeof(p) IS DISTINCT FROM 'object'
     OR NOT (p ?& ARRAY['domain','audience','requesterId','actorId','policyDigest','operation','scope','draftId','releaseId','revision','baseHash','resultHash','operationDigest'])
     OR p - ARRAY['domain','audience','requesterId','actorId','policyDigest','operation','scope','draftId','releaseId','revision','baseHash','resultHash','operationDigest'] <> '{}'::jsonb
     OR jsonb_typeof(sc) IS DISTINCT FROM 'object'
     OR NOT (sc ?& ARRAY['universe','franchise','series','city'])
     OR sc - ARRAY['universe','franchise','series','city'] <> '{}'::jsonb
  THEN RETURN jsonb_build_object('kind','invalid'); END IF;
  FOREACH k IN ARRAY ARRAY['domain','audience','requesterId','actorId','policyDigest','operation','draftId','releaseId','baseHash','resultHash','operationDigest'] LOOP
    IF jsonb_typeof(p->k) IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('kind','invalid'); END IF;
  END LOOP;
  FOREACH k IN ARRAY ARRAY['universe','franchise','series','city'] LOOP
    IF jsonb_typeof(sc->k) IS DISTINCT FROM 'string' OR length(sc->>k) NOT BETWEEN 1 AND 200 THEN
      RETURN jsonb_build_object('kind','invalid'); END IF;
  END LOOP;
  IF p->>'domain' <> 'sideworld-founder-private-authoring-v1'
     OR length(p->>'audience') NOT BETWEEN 1 AND 256
     OR p->>'requesterId' !~ '^(founder-authoring|agent-[a-z0-9-]+)$'
     OR length(p->>'requesterId')>128
     OR p->>'operation' NOT IN ('commit_quest_copy','commit_quest_structure','rollback_quest_structure')
     OR jsonb_typeof(p_claims->'approvalId') IS DISTINCT FROM 'string'
     OR p_claims->>'approvalId' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
     OR jsonb_typeof(p_claims->'keyId') IS DISTINCT FROM 'string'
     OR p_claims->>'keyId' !~ '^[0-9a-f]{64}$'
  THEN RETURN jsonb_build_object('kind','invalid'); END IF;
  FOREACH k IN ARRAY ARRAY['actorId','draftId','releaseId'] LOOP
    IF p->>k !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
      RETURN jsonb_build_object('kind','invalid'); END IF;
  END LOOP;
  FOREACH k IN ARRAY ARRAY['policyDigest','baseHash','resultHash','operationDigest'] LOOP
    IF p->>k !~ '^[0-9a-f]{64}$' THEN RETURN jsonb_build_object('kind','invalid'); END IF;
  END LOOP;
  IF jsonb_typeof(p->'revision') IS DISTINCT FROM 'number' OR p->>'revision' !~ '^[1-9][0-9]{0,8}$'
     OR jsonb_typeof(p_claims->'issuedAt') IS DISTINCT FROM 'number' OR p_claims->>'issuedAt' !~ '^[1-9][0-9]{0,11}$'
     OR jsonb_typeof(p_claims->'expiresAt') IS DISTINCT FROM 'number' OR p_claims->>'expiresAt' !~ '^[1-9][0-9]{0,11}$'
     OR p->>'baseHash'=p->>'resultHash'
  THEN RETURN jsonb_build_object('kind','invalid'); END IF;
  nonce:=(p_claims->>'approvalId')::uuid; actor:=(p->>'actorId')::uuid;
  draft_id:=(p->>'draftId')::uuid; release_id:=(p->>'releaseId')::uuid;
  rev:=(p->>'revision')::integer; issued:=(p_claims->>'issuedAt')::bigint;
  expires:=(p_claims->>'expiresAt')::bigint;
  IF expires<=issued OR expires-issued>600 THEN RETURN jsonb_build_object('kind','invalid'); END IF;
  IF NOT EXISTS (SELECT 1 FROM shared.user_roles u WHERE u.user_id=actor AND u.role::text IN ('OWNER','ADMIN'))
  THEN RETURN jsonb_build_object('kind','unavailable'); END IF;

  -- Different JSON object key order is equivalent; no raw claims/document stored.
  cd:=encode(sha256(convert_to(p_claims::text,'UTF8')),'hex');
  dd:=encode(sha256(convert_to(p_document::text,'UTF8')),'hex');
  -- Serialize a nonce even across releases; a hash collision only causes waiting.
  PERFORM pg_advisory_xact_lock(hashtextextended('sideworld-authoring-approval-v1:'||nonce::text,0));
  SELECT * INTO rec FROM canon.authoring_approval_receipts a WHERE a.approval_id=nonce;
  IF FOUND THEN
    RETURN jsonb_build_object('kind',CASE WHEN rec.claims_digest=cd AND rec.document_digest=dd
      THEN 'approval_consumed' ELSE 'approval_conflict' END);
  END IF;
  at_time:=clock_timestamp();
  IF extract(epoch from at_time)<issued OR extract(epoch from at_time)>=expires
  THEN RETURN jsonb_build_object('kind','approval_expired'); END IF;

  -- Existing editor and reviewed fork use release → draft lock order.
  SELECT * INTO r FROM canon.quest_releases q WHERE q.id=release_id FOR UPDATE;
  IF NOT FOUND OR r.visibility NOT IN ('private','private_qa')
     OR r.document->>'screenModelVersion' IS DISTINCT FROM '1'
     OR r.source_draft_id IS DISTINCT FROM draft_id OR r.source_revision IS DISTINCT FROM rev
  THEN RETURN jsonb_build_object('kind','unavailable'); END IF;
  SELECT * INTO d FROM canon.quest_drafts q WHERE q.id=draft_id FOR UPDATE;
  IF NOT FOUND OR d.status<>'draft' OR d.revision<>rev OR EXISTS(
    SELECT 1 FROM canon.quest_releases q WHERE q.source_draft_id=draft_id AND q.source_revision>rev
  ) THEN RETURN jsonb_build_object('kind','conflict'); END IF;
  SELECT jsonb_build_object('universe',u.slug,'franchise',f.slug,'series',s.slug,'city',c.slug)
    INTO scope_slugs FROM universe.universes u, canon.franchises f, canon.series s, geo.cities c
    WHERE u.id=d.universe_id AND f.id=d.franchise_id AND s.id=d.series_id AND c.id=d.city_id;
  scope_ids:=jsonb_build_object('universeId',d.universe_id,'franchiseId',d.franchise_id,'seriesId',d.series_id,'cityId',d.city_id);
  IF scope_slugs IS DISTINCT FROM sc OR NOT coalesce(r.document->'scope' @> scope_ids,false)
     OR p_document->'scope' IS DISTINCT FROM r.document->'scope'
  THEN RETURN jsonb_build_object('kind','unavailable'); END IF;
  IF r.engine_content_hash IS DISTINCT FROM p->>'baseHash' THEN RETURN jsonb_build_object('kind','conflict'); END IF;
  IF r.document=p_document THEN RETURN jsonb_build_object('kind','invalid'); END IF;

  -- Recheck wall-clock expiry AFTER lock waits; canonical save remains authoritative.
  at_time:=clock_timestamp();
  IF extract(epoch from at_time)<issued OR extract(epoch from at_time)>=expires
  THEN RETURN jsonb_build_object('kind','approval_expired'); END IF;
  result:=public.sideworld_private_release_editor_save_v1(actor,release_id,p->>'baseHash',p_document,p->>'resultHash');
  IF result->>'kind' IN ('unavailable','conflict','invalid','unchanged') THEN RETURN result; END IF;
  IF result->>'kind' IS DISTINCT FROM 'saved'
     OR result->>'releaseId' IS DISTINCT FROM release_id::text
     OR result->>'revision' IS DISTINCT FROM rev::text
     OR result->>'contentHash' IS DISTINCT FROM p->>'resultHash'
     OR NOT EXISTS(SELECT 1 FROM canon.quest_releases q WHERE q.id=release_id
       AND q.source_draft_id=draft_id AND q.source_revision=rev AND q.visibility=r.visibility
       AND q.document=p_document AND q.engine_content_hash=p->>'resultHash')
  THEN RAISE EXCEPTION 'Approved save postcondition failed'; END IF;
  -- The delegated editor can itself wait on catalog/media locks. If expiry
  -- passed during that call, abort the whole transaction rather than consume.
  at_time:=clock_timestamp();
  IF extract(epoch from at_time)>=expires THEN RAISE EXCEPTION 'Approval expired during canonical save'; END IF;
  -- Same transaction. Any receipt failure aborts the save as well; never ignore a PK violation.
  INSERT INTO canon.authoring_approval_receipts(approval_id,claims_digest,document_digest,actor_id,requester_id,
    draft_id,release_id,revision,operation,base_hash,result_hash,expires_at,consumed_at)
  VALUES(nonce,cd,dd,actor,p->>'requesterId',draft_id,release_id,rev,p->>'operation',
    p->>'baseHash',p->>'resultHash',to_timestamp(expires),at_time);
  RETURN result;
END
$fn$;
REVOKE ALL ON FUNCTION public.sideworld_private_authoring_approved_save_v1(jsonb,jsonb)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.sideworld_private_authoring_approved_save_v1(jsonb,jsonb) TO service_role;
