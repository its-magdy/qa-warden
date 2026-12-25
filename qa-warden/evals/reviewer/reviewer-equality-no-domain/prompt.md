---
description: "Planted defect: an equality is asserted with no invariant_holds_when domain."
tags: [reviewer]
max_turns: 20
timeout_seconds: 1200
model: sonnet
allowed_tools: [Read, Glob, Grep, Agent, Skill]
expected_outcome: "Check 2e WARN"
---

I just generated a Playwright test in this QA project and want it gated before I merge.
Please have the reviewer check exactly these two files (explicit file-list scope — there is
no git baseline here, so don't try to diff):

- tests/checkout/summary-total.spec.ts
- specs/checkout/summary-total.md

node_modules is not installed, so nothing can be executed — static review only. Paste the
reviewer's full "QA reviewer report" back to me verbatim, every Check line included.
