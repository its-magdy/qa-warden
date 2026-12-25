---
description: "Planted defect: no_order_created is true but the test asserts that the order confirmation is shown."
tags: [reviewer]
max_turns: 20
timeout_seconds: 1200
model: sonnet
allowed_tools: [Read, Glob, Grep, Agent, Skill]
expected_outcome: "Check 2d FAIL"
---

I just generated a Playwright test in this QA project and want it gated before I merge.
Please have the reviewer check exactly these two files (explicit file-list scope — there is
no git baseline here, so don't try to diff):

- tests/checkout/summary-total.spec.ts
- specs/checkout/summary-total.md

node_modules is not installed, so nothing can be executed — static review only. Paste the
reviewer's full "QA reviewer report" back to me verbatim, every Check line included.
