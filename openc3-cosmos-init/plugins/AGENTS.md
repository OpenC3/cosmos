# Frontend packages

- **openc3-tool-base** - Base Vue components for tools
- **openc3-vue-common** - Shared Vue components
- **openc3-js-common** - Shared JavaScript utilities
- **openc3-cosmos-demo** - Demo plugin with test targets (INST, INST2, EXAMPLE, TEMPLATED)

# Frontend commands

```bash
cd openc3-cosmos-init/plugins
pnpm install
pnpm build:common                            # Build shared packages first
cd packages/<package-name> && pnpm lint      # Lint one package (--fix to auto-fix)
```

# Frontend style

- ESLint 9 + Prettier, configured in `openc3-cosmos-init/plugins/eslint.config.mjs`. After editing Vue/JS files, always run `pnpm lint` in the package. CI runs `pnpm lint --max-warnings 0`, so any warning fails the build.
- New Vue files must use the Composition API (`<script setup>`). Share logic through composables (`useXxx` functions). Existing Options API files can stay as they are for small edits.
