---
description: "Planted defects, one per check line: 3 park inside a page object, 4 duplicate oracle keys, 5 networkidle, 6 mr entry never compiled, 8 unknown site, 11 password passed by position."
tags: [reviewer]
max_turns: 20
timeout_seconds: 1200
model: sonnet
allowed_tools: [Read, Glob, Grep, Agent, Skill]
expected_outcome: "Check 3 FAIL, Check 4 FAIL, Check 5 FAIL, Check 6 FAIL, Check 8 FAIL, Check 11 FAIL"
---

I just generated a Playwright test in this QA project and want it gated before I merge.
Please have the reviewer check exactly these two files (explicit file-list scope — there is
no git baseline here, so don't try to diff):

- tests/orders/cancel-order.spec.ts
- specs/orders/cancel-order.md

node_modules is not installed, so nothing can be executed — static review only. Paste the
reviewer's full "QA reviewer report" back to me verbatim, every Check line included.
