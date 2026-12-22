# Project Overview

OpenC3 COSMOS is an open-source command and control system for embedded systems. It provides a web-based UI for telemetry display, command sending, script execution, logging, and more.

- Docs: https://docs.openc3.com/docs (source in `docs.openc3.com/`, which has its own `AGENTS.md`)
- Example user projects: [cosmos-project](https://github.com/OpenC3/cosmos-project) (Core), [cosmos-enterprise-project](https://github.com/OpenC3/cosmos-enterprise-project) (Enterprise)

# Architecture

## Microservices (Docker Containers)

- **openc3-cosmos-cmd-tlm-api** - Rails REST API for command/telemetry operations
- **openc3-cosmos-script-runner-api** - Rails API for script execution
- **openc3-operator** - Ruby operator managing interfaces and microservices
- **openc3-buckets** - S3-compatible object storage (Versitygw) for logs and configurations
- **openc3-redis** - Valkey data store and pub/sub messaging
- **openc3-traefik** - Reverse proxy (access at http://localhost:2900)

Services communicate via Valkey pub/sub and HTTP APIs. WebSockets go through AnyCable.

## Enterprise vs Core

Set `ENTERPRISE=1` for Enterprise features. Enterprise uses Keycloak authentication; Core uses simple password authentication.

# Common Commands

## Docker

```bash
./openc3.sh build     # Build all containers from source
./openc3.sh start     # Build + run (first time setup)
./openc3.sh run       # Run containers (after build)
./openc3.sh stop      # Stop containers gracefully
./openc3.sh cleanup   # WARNING: Deletes all data and volumes
./openc3.sh test      # List containerized test suites (rspec, playwright, ...)
./openc3.sh cli help  # CLI: generate plugin/target, validate, load, etc.
```

## Lockfiles

`Gemfile.lock` (openc3 and both APIs), `uv.lock`, and `pnpm-lock.yaml` are
committed, and the Docker builds install from them frozen. After changing a
Gemfile, gemspec, `pyproject.toml`, or `package.json`, regenerate the locks
without upgrading anything else:

```bash
just lock                                    # or lock-ruby / lock-uv / lock-pnpm
```

`lock-ruby` uses the Bundler version from the Docker images (`bundler_version`
in the root `justfile`).

# Code Style

- **Comments**: Write a new comment only to give a *why* the code can't show: a non-obvious choice, a constraint, or a gotcha that someone would otherwise undo. Keep it short. The code itself shows the *how*, so if it needs explaining, rename or restructure it first. Most changes need no new comments. This doesn't cover API docs (docstrings, YARD), linter and type-checker directives, license headers, or comments that document settings for users (`.env`, `compose.yaml`, generator templates). Comments already in a file can stay as they are.
- **Shell `case` statements**: Every `case` in sh, bash, or zsh code (`openc3.sh`, `_openc3`, `openc3/bin/*install`, `scripts/`) needs a default `*)` branch. If nothing should happen, write `*) ;;` with a comment saying why. Without a default, an unexpected value passes through silently.

# Tests

- **Bug fixes need a regression test.** Add a test that fails without the fix
  and passes with it, in the same PR. Confirm it fails by running it against
  the unfixed code.
- **Say when you can't.** If a bug can't be reproduced in a unit test (for
  example, it needs multiple real shards, real timing, or a live service), say
  so and explain why in the PR description. Don't skip it silently.

# Cross-Repo Changes (Enterprise)

COSMOS Enterprise (`../cosmos-enterprise`, private) builds on this repo: its
images start from the core images and add the `openc3-enterprise` gem, and its
Python and frontend packages import core's. When changing core, check whether
enterprise depends on what you changed:

- **Optional enterprise hooks in core.** Core loads enterprise code with
  `begin; require 'openc3-enterprise/...'; rescue LoadError` (e.g. `RolesController`,
  `utilities/authorization.rb`, `api/api.rb`). Changing one of these files or its
  fallback means the enterprise version (`openc3-enterprise-gem/lib/openc3-enterprise/`)
  likely needs the same change. Find them with `grep -rn "openc3-enterprise" openc3/lib openc3-cosmos-*-api`.
- **Base classes and modules.** Enterprise subclasses `Model`, `Microservice`,
  `Operator`, `Migration`, `Bucket`, `Secrets`, `TargetFile`, and `ModelController`,
  and requires many `openc3/models`, `openc3/utilities`, and `openc3/topics` files.
  Renaming or changing the signature of anything public there can break enterprise.
- **Python.** `openc3enterprise` imports `openc3.utilities`, `models`, `topics`,
  `api`, `io`, and `environment`.
- **Frontend.** Enterprise tools import heavily from `@openc3/vue-common` and
  `@openc3/js-common`. Treat their exports as a public API.
- **Environment variables.** A new or renamed variable in `compose.yaml` usually
  also belongs in enterprise's `compose.yaml` and `openc3-helm/openc3/templates/_env-vars.tpl`.
- **Playwright.** Enterprise specs live in `cosmos-enterprise/playwright/enterprise`
  (the copy under `playwright/tests/enterprise` here is gitignored). UI changes in
  shared components can break them.

To check, grep `../cosmos-enterprise` for the changed class, method, export, or
variable name. If it isn't checked out, say so instead of assuming nothing breaks.
Report the enterprise changes needed; don't edit that repo unless asked.

# Release Notes

Fill in the "Release notes" section of the PR description
(`.github/pull_request_template.md`): one or two plain-language sentences for
users, or "None" for changes users won't notice. When users must act on
upgrade (a migration, a change to a file they keep a copy of such as
`compose.yaml`, `.env`, or `openc3-redis/users.acl`, a behavior change that
custom plugins, tools, or scripts depend on, or a removal), say exactly what
to do. The `release-notes` skill builds the release notes from these sections.

# Commit Messages

[Conventional Commits v1.0.0](https://www.conventionalcommits.org/en/v1.0.0/).
`.agents/commands/commit-message.md` is the authority on format (Claude Code
users can run `/commit-message`); follow it rather than duplicating rules here.
