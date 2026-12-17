# Atomic private authoring approval consumption V1 — review only

## Boundary
This is an additive SQL **proposal**, outside the migration directory. It is not an installed migration. The existing Studio private release editor remains the single save authority. Ordinary editor callers are unchanged. This proposal adds a service-role-only wrapper and a private receipt ledger, not a second editor, second canonical model, public route, agent identity category, or issuer.

The trusted Studio server must authenticate the actor, resolve existing OLYMPUS identity and current policy, obtain and verify a founder Ed25519 signature against the exact canonical preview, check issuer/key/audience, TTL, operation semantics and hashes, and recompute the candidate using the existing editor. The database cannot independently verify that signature; **never expose this RPC to untrusted clients or pass through caller-supplied claims**. The existing service credential remains a privileged trust boundary. Rollback must use a fresh approval and the existing authenticated restore receipt.

## Atomicity
A transaction-level advisory lock serializes one approval UUID even across release targets. A durable primary key prevents re-use across restarts and ABA state changes. Lock order: approval nonce → existing release → existing parent draft (same canonical lock order as save/fork). Compare exact bound release, draft, revision, four scope slugs, canonical scope IDs, private visibility, latest revision, expected hash and wall-clock expiry after waiting. Call the existing save RPC. Verify the postcondition and insert the receipt in the same transaction; any insertion failure rolls back the save. A rejected save has no receipt.

- `saved`: canonical update and receipt committed together.
- `approval_consumed`: exact nonce/claims/candidate already consumed; no mutation. This is a non-write outcome, not a claim the original result is still the current release.
- `approval_conflict`: nonce already bound to other claims or document; no mutation.
- `approval_expired`, `unavailable`, `invalid`, `conflict`: fail closed. Existing editor statuses are retained.
- Database errors: fail closed, transaction rollback; never retry via the old unguarded save.

Digests here are PostgreSQL sha256 of normalized JSONB representations for receipt identity only, **not** the Ed25519 signing serialization or engine content hash. No raw signatures, full claims, quest documents, or signing secrets are stored in receipts. Audit identifiers and signed base/result hashes are retained. RLS is enabled with no client policies; no direct table privileges for anon/authenticated/service_role. Do not add a purge job: deleting receipts could re-enable old approvals in ABA scenarios.

## Disposable evidence
Database CI uses the existing local Docker Supabase stack, installs this review proposal and the reviewed fork proposal only at the end of clean migration replay, runs synthetic sequential tests transactionally, then two independent SQL sessions for actual contention. It tests invalid and expired permits, wrong scope/actor/hash, rejection without consumption, forced receipt insert rollback, successful save, exact replay, changed candidate, cross-target nonce, ABA with fresh rollback permit, superseded revision via actual reviewed fork, competing approvals, expiry while blocked, ACLs and safe disable retaining receipts. The next workflow step discards the local database. No linked DB command, production data, or secret is needed.

## Production gate
Before activation, reconcile the exact production function definitions and migration ledger, review grants/role ownership and backup/restore readiness, generate a proper migration with the pinned CLI, rehearse on a production-compatible isolated database, verify current Studio preview/approval implementation and trusted caller integration, and obtain explicit founder production authorization. The CI baseline may differ from the current deployed editor's catalog fingerprint carry-forward behavior; the wrapper delegates to the existing save and does not replace that code. That production variant must be rehearsed before activation.

Disable by revoking execution of the new RPC only; keep the durable receipts and do not revert to the legacy save for approved operations. A later re-enable must audit and reuse the existing ledger, never recreate it. Before initial activation, DDL can be rolled back in the rehearsal transaction. No production DDL or activation is authorized by this proposal.
