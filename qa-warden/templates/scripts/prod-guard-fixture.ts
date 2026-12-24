// prod-guard for the SPECS — the layer that applies whatever config a run uses.
//
// playwright.config.ts runs scripts/prod-guard.ts as its globalSetup. Another config
// (`npx playwright test -c other.config.ts`) does not, and used to drive a production host with no
// check at all. Specs import `test` from the fixtures/test.ts barrel under any config, so the
// barrel builds on the `test` exported below and each such spec brings the guard with it:
//
//     import { test as base } from "../scripts/prod-guard-fixture";   // not "@playwright/test"
//
// Two checks, both with scripts/prod-guard-core.mjs's verdict (QA_ALLOW_PROD=1 included):
//   1. In a worker process, importing this file screens the env vars. A refusal throws, so the spec
//      file never loads there: none of its tests or hooks run, not even an afterAll that cleans up
//      over the API. Worker processes only (Playwright sets TEST_WORKER_INDEX in each): `--list`,
//      `tsc` and the main process import specs too, and must keep working on an unconfigured .env.
//   2. The running config may hardcode a `baseURL` that no env var shows. It is known only once the
//      worker has its project, so an automatic worker fixture screens it, before the first hook. A
//      refusal there ENDS THE WORKER instead of throwing: a throw is only a test failure, so
//      Playwright would go on to run the file's remaining hooks (an afterAll that deletes over the
//      API), and a `test.fail()` test would count the refusal as its expected failure and pass.
//
// Under the shipped playwright.config.ts both only repeat what its globalSetup already checked.
//
// NOT covered: a spec that imports `test` from "@playwright/test" instead of the barrel; a URL a
// spec writes out itself (`page.goto("https://…")`, `test.use({ baseURL: "https://…" })`); a
// config's own globalSetup or webServer; a production host with no telltale name. For check 2 only: an
// `auto` fixture from a file built on "@playwright/test" and merged in front of this one
// (`mergeTests(seed, guarded)`) is set up first. Build every fixture file on this `test`.
//
// Toolkit-owned and edit-denied (.claude/settings.json); /qa-warden:init --resync refreshes it.

import { writeSync } from 'node:fs';
import { test as base } from '@playwright/test';
import { refuseUnsafeTargets } from './prod-guard';

if (process.env.TEST_WORKER_INDEX !== undefined) refuseUnsafeTargets();

export const test = base.extend<{}, { prodGuard: void }>({
  prodGuard: [
    async ({}, use, workerInfo) => {
      const { baseURL } = workerInfo.project.use;
      try {
        refuseUnsafeTargets(baseURL ? [baseURL] : []);
      } catch (error) {
        // Straight to the file descriptor: process.exit() drops what is still buffered. Playwright
        // then reports "worker process exited unexpectedly" for the test, below this message.
        writeSync(2, `\n${(error as Error).message}\n\n`);
        process.exit(1);
      }
      await use();
    },
    { scope: 'worker', auto: true },
  ],
});
