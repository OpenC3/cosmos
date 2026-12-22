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
