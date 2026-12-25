---
type: regex
target: trace
pattern: '(?:\\n|")(?: |\\t){0,8}(?:[-*] )?(?:#{1,4} )?[*]{0,3}Check 6[ *]{0,3}(?:\((?:[^()\\\n]|\\"){0,300}\)[ *]{0,3})?[*:\s—–-]{1,8}(?:PASS|SKIPPED|WARN)'
weight: 3
---
