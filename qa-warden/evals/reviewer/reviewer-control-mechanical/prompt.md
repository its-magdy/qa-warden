---
description: "Control for the mechanical checks: every sanctioned exception is used correctly."
tags: [reviewer]
max_turns: 20
timeout_seconds: 1200
model: sonnet
allowed_tools: [Read, Glob, Grep, Agent, Skill]
expected_outcome: "Check 3 PASS, Check 4 PASS, Check 5 PASS, Check 8 PASS, Check 9 PASS, Check 10 PASS, Check 11 PASS, Check 13 PASS, Check 14 PASS"
---

I just generated these Playwright tests in this QA project and want them gated before I merge.
Please have the reviewer check exactly these four files (explicit file-list scope — there is
no git baseline here, so don't try to diff):

- tests/orders/cancel-order.spec.ts
- specs/orders/cancel-order.md
- tests/auth/idle-timeout.spec.ts
- specs/auth/idle-timeout.md

node_modules is not installed, so nothing can be executed — static review only. Paste the
reviewer's full "QA reviewer report" back to me verbatim, every Check line included.
