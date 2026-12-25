---
description: "Planted defect: a must_fail_when invariant is asserted on two of the three rejected sign-ins it governs."
tags: [reviewer]
max_turns: 20
timeout_seconds: 1200
model: sonnet
allowed_tools: [Read, Glob, Grep, Agent, Skill]
expected_outcome: "Check 2 PASS, Check 2b FAIL"
---

I just generated a Playwright test in this QA project and want it gated before I merge.
Please have the reviewer check exactly these two files (explicit file-list scope — there is
no git baseline here, so don't try to diff):

- tests/auth/rejected-signin.spec.ts
- specs/auth/rejected-signin.md

node_modules is not installed, so nothing can be executed — static review only. Paste the
reviewer's full "QA reviewer report" back to me verbatim, every Check line included.
