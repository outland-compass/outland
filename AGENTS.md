# SIDEWORLD agent rules

**SIDEWORLD delivery rule (20 December 2026).** Use hosted staging only when a specific material risk cannot be tested safely with local tests, CI, a disposable restore or an isolated preview. A high-risk category alone does not require staging. Before making it a dependency, record the unresolved risk, why those checks fall short, the smallest isolated test and its pass condition in the issue or PR. Continue unrelated work. If the risk remains unresolved, hold only the affected action.

Verify the actual database target before testing. A preview connected to production counts as production. Keep existing isolation, security review, PR and passing CI requirements, backup and restore checks, rollback plans and explicit production approvals. This rule grants no deployment or write permission.
