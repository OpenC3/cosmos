# Playwright E2E

```bash
cd playwright
pnpm install
./playwright.sh install-playwright
./playwright.sh build-plugin                 # Required before running tests
pnpm test:parallel                           # *.p.spec.ts
pnpm test:serial                             # *.s.spec.ts
pnpm playwright test ./tests/command-sender.p.spec.ts --project=chromium
pnpm test:enterprise                         # Enterprise suite
PWDEBUG=1 pnpm test:parallel --headed        # Debug mode
```

Set `ENTERPRISE=1` to run against Enterprise, which logs in through Keycloak (Core uses the simple password). The `test:enterprise*` scripts set it for you. Outside Playwright the stack detects Enterprise itself (`OPENC3_ENTERPRISE` in `openc3.sh`).

Before running the Enterprise tests, copy the specs from `cosmos-enterprise` into `playwright/tests/enterprise/`. That copy is gitignored and gets overwritten, so make any change to an Enterprise test in `cosmos-enterprise/playwright/enterprise`, never in the copy:

```bash
rsync -a --delete ../../cosmos-enterprise/playwright/enterprise/ tests/enterprise/   # from playwright/
```
