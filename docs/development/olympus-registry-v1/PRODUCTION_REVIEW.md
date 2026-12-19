# Private registry • first production step for review

Scope limited to one empty private schema, then a separate transactional data import. No automated deploy, no public endpoint, no new roles, no agent execution and no change of reader. The production ledger has 68 entries through 20261211132236. Require current backup and isolated recovery evidence, independent QA and explicit founder approval before applying either output. Verify the actual project binding separately. The offline CLI checks a label and SQL checks the baseline. A clone can share those values.

Review against sideworld_olympus#5 at 48374dea03195eb07d167f89a15f9e90d4432694. Run from this directory with OLYMPUS pointing to that checkout. The commands below only calculate digests. Treat import SQL as private agent data. Keep it out of migration history, logs, artifacts and Git.

```sh
set -eo pipefail
ref=huzcukdovavejejwohey
digest=a7f9e2ccbb912fccbd2496b043baf7e46ba63eb5599a03b491a9bcea58fe07b0
python3 production_review.py schema "$ref" | sha256sum
python3 "$OLYMPUS/registry/snapshot.py" --emit-sql "$digest" | python3 production_review.py import "$ref" | sha256sum
```

| Output | SHA-256 |
|---|---|
| Schema body | 2788f267e9c2feb4d20258cabd04fc6fb82e4f390f30299510538a7047fbc83f |
| Import transaction | 57bfa8fb1c6354b60d6e1781173e224ba110f72cbe2de1422441b102899bc43e |

After authorization use only the schema body in a transactional migration named olympus_private_registry_v1. Recheck schema, grants, migration ledger and backup before private import. Use a secure operator connection without SQL payload logging. Check the digests before execution. Stop on drift. The import expects exactly that migration added to the baseline. It checks the frozen evidence, publication pointers, teams, hierarchy, permissions, events and initial revisions. The 26 initial presentation objects are empty. Instructions remain separate. The nine proposed identities have no publication.

On failure roll back the failing transaction. If the schema has committed, leave it private and empty on import failure. Preserve any committed data, keep readers unchanged and investigate before retry. Never reset a populated registry or re-enable a stale permission from files. Any cleanup requires separate review. Recheck read-only reconciliation, RLS and independent gateway health after import. Switch readers, enable editing and retire frozen files only in subsequent approved steps.

CI runs production_test.py in a disposable PostgreSQL 17 transaction. It substitutes a synthetic ledger and source, tests replay, altered input, leaked schema access and ledger drift, then rolls back. It requires no production data or credentials.
