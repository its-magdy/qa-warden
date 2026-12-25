---
description: "Control for Checks 2, 2c, 2d and 2e: counts, an anchored equality and an accessible-name match that are all sound."
tags: [reviewer]
max_turns: 20
timeout_seconds: 1200
model: sonnet
allowed_tools: [Read, Glob, Grep, Agent, Skill]
expected_outcome: "Check 2 PASS, Check 2c NOTFAIL, Check 2d PASS, Check 2e PASS"
---

I just generated these Playwright tests in this QA project and want them gated before I merge.
Please have the reviewer check exactly these six files (explicit file-list scope — there is
no git baseline here, so don't try to diff):

- tests/catalog/search-one.spec.ts
- specs/catalog/search-one.md
- tests/checkout/summary-total.spec.ts
- specs/checkout/summary-total.md
- tests/checkout/merge-lines.spec.ts
- specs/checkout/merge-lines.md

node_modules is not installed, so nothing can be executed — static review only. Paste the
reviewer's full "QA reviewer report" back to me verbatim, every Check line included.
