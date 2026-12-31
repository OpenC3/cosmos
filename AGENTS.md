# Project Overview

OpenC3 COSMOS is an open-source command and control system for embedded systems. It provides a web-based UI for telemetry display, command sending, script execution, logging, and more.

- Docs: https://docs.openc3.com/docs (source in `docs.openc3.com/`)
- Example user projects: [cosmos-project](https://github.com/OpenC3/cosmos-project) (Core), [cosmos-enterprise-project](https://github.com/OpenC3/cosmos-enterprise-project) (Enterprise)

# Architecture

## Microservices (Docker Containers)

- **openc3-cosmos-cmd-tlm-api** - Rails REST API for command/telemetry operations
- **openc3-cosmos-script-runner-api** - Rails API for script execution
- **openc3-operator** - Ruby operator managing interfaces and microservices
- **openc3-buckets** - S3-compatible object storage (Versitygw) for logs and configurations
- **openc3-redis** - Valkey data store and pub/sub messaging. `openc3-redis-ephemeral` runs the same image for ephemeral data.
- **openc3-tsdb** - QuestDB time-series database for telemetry history
- **openc3-traefik** - Reverse proxy (access at http://localhost:2900)
- **openc3-cosmos-init** - Init container that builds and installs the built-in tools and plugins (frontend packages in `openc3-cosmos-init/plugins/`) on startup

Not services: `openc3-ruby` and `openc3-node` are base images the others build from, and `openc3-anycable` holds the prebuilt anycable-go binaries bundled into the cmd-tlm-api image.

Services communicate via Valkey pub/sub and HTTP APIs. WebSockets go through AnyCable.

# Build and Dependencies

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

`Gemfile.lock`, `uv.lock`, and `pnpm-lock.yaml` are committed. After changing a
Gemfile, gemspec, `pyproject.toml`, or `package.json`, run `just lock` (or
`lock-ruby` / `lock-uv` / `lock-pnpm`) to regenerate them without upgrading anything else.

# Before Changing Code

Read the `AGENTS.md` nearest the files you're changing; it may not load automatically.

- **Ruby and Python, anywhere except ERB templates in `openc3/templates`:** lines you add or change must pass lint. See `openc3/lib/AGENTS.md` (Ruby) or `openc3/python/AGENTS.md` (Python).
- **Core library:** change Ruby and Python together, with tests in both (`ruby-python-parity` skill).
- **Redis, topics, or TSDB:** use the `sharding` skill. Mistakes can pass local tests.
- **Scripting API:** use the `scripting-api-docs` skill.
- **`since:` in `openc3/data/config/*.yaml`:** write `_Coming Soon_`, never a version number.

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
enterprise depends on what you changed. A new or renamed variable in
`compose.yaml` usually also belongs in `cosmos-enterprise/compose.yaml` and
`cosmos-enterprise/openc3-helm/openc3/templates/_env-vars.tpl`.

To check, grep `../cosmos-enterprise` for the changed class, method, export, or
variable name. If it isn't checked out, say so instead of assuming nothing breaks.
Report the enterprise changes needed; don't edit that repo unless asked.

# Pull Requests and Commits

Fill in the "Release notes" section of the PR description
(`.github/pull_request_template.md`); the template says what to write.

Commit messages use Conventional Commits, e.g. `fix(cmd-sender): handle empty
history time`. Use the `commit-message` skill.
