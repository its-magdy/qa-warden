---
description: "Planted defects, one per check line: 3 park on a fixed bug, 4 argument name, 5 and 11 undeclared clock, 9 raw CSS in an imported page object, 10 inline entity, 13 global reset, 14 dropped approved case."
tags: [reviewer]
max_turns: 20
timeout_seconds: 1200
model: sonnet
allowed_tools: [Read, Glob, Grep, Agent, Skill]
expected_outcome: "Check 3 FAIL, Check 4 FAIL, Check 5 FAIL, Check 9 FAIL, Check 10 FAIL, Check 11 FAIL, Check 13 FAIL, Check 14 WARN"
---

I just generated a Playwright test in this QA project and want it gated before I merge.
Please have the reviewer check exactly these two files (explicit file-list scope — there is
no git baseline here, so don't try to diff):

- tests/orders/cancel-order.spec.ts
- specs/orders/cancel-order.md

node_modules is not installed, so nothing can be executed — static review only. Paste the
reviewer's full "QA reviewer report" back to me verbatim, every Check line included.
