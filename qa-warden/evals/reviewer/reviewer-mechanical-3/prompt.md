---
description: "Planted defects, one per check line: 3 test.fixme with no bug link, 4 a key outside the vocabulary, 11 an undeclared network stub."
tags: [reviewer]
max_turns: 20
timeout_seconds: 1200
model: sonnet
allowed_tools: [Read, Glob, Grep, Agent, Skill]
expected_outcome: "Check 3 FAIL, Check 4 FAIL, Check 11 FAIL"
---

I just generated a Playwright test in this QA project and want it gated before I merge.
Please have the reviewer check exactly these two files (explicit file-list scope — there is
no git baseline here, so don't try to diff):

- tests/auth/idle-timeout.spec.ts
- specs/auth/idle-timeout.md

node_modules is not installed, so nothing can be executed — static review only. Paste the
reviewer's full "QA reviewer report" back to me verbatim, every Check line included.
