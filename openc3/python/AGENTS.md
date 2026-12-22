# Python

```bash
cd openc3/python
uv sync                                      # Create venv and install dependencies
uv run pytest test/path/to/test.py           # Run a test file
just verify-changed                          # Format, lint, and test changed files
just verify                                  # Format, lint, and test everything
```

Run `just` to list all recipes. Always invoke tools via `uv run` rather than activating the venv.

# Python style

- Ruff for lint and format, configured in `openc3/python/pyproject.toml`. Minimum supported Python is 3.10 (ruff `target-version = "py310"`), so don't use syntax newer than that. Commit `uv.lock` with any dependency change.
- All three of these must pass for any Python code you write, before you commit. Run them from `openc3/python` on the files you touched (paths relative to `openc3/python`):
  ```bash
  uv run ruff format --check <files>
  uv run ruff check <files>
  uv run ty check <files>
  ```
  A ty diagnostic in your code is a failure. CI runs ty as advisory, but that doesn't relax this rule. New files must pass all three with no errors. In existing files, no line you added or changed may produce an error. Errors that were already there on lines you didn't touch don't block your change.

# Python docstrings and type hints

Every Python function or method you add or change under `openc3/python/openc3`
gets a Google-style docstring and full type hints, in any package. The docstring
opens with a one-line summary, then `Args:`, `Returns:`, and `Raises:` for each
that applies. The same change that edits a method's parameters, return value, or
behavior updates its docstring and annotations. Ruff's `D` and `ANN` rules
enforce this only for the packages listed in `per-file-ignores` in
`openc3/python/pyproject.toml` (currently `openc3/api` and `openc3/script`), so
elsewhere you are the check. When you convert a whole package, add it there.
Ruff can't check that they're accurate, so:

- Make return types truthful: read what the method returns (often a model
  method) and use `Any` when the shape varies, rather than a guess. COSMOS
  Enterprise's MCP server builds tool schemas from `openc3.script` signatures,
  so a wrong type breaks MCP clients, not just type checkers.
- Type `RAW`/`CONVERTED`/`FORMATTED` parameters with `ValueType` or
  `OverrideValueType` from `openc3/python/openc3/api/api_types.py`.
- Follow the existing modules (e.g. `openc3/python/openc3/api/tlm_api.py`) for
  calling styles, `Deprecated: use x.` notes, and `scope: str = OPENC3_SCOPE`.

# Ruby and Python parity

Most of the core library exists in both languages, and users can write targets,
interfaces, and scripts in either. When you change Python here, find the Ruby
equivalent and change it too, including its tests (a regression test goes in
both the spec and the pytest file):

- `openc3/python/openc3/<dir>/<name>.py` ↔ `openc3/lib/openc3/<dir>/<name>.rb`
- `openc3/python/test/<dir>/test_<name>.py` ↔ `openc3/spec/<dir>/<name>_spec.rb`
- Class and method names usually match (`CamelCase` classes, `snake_case`
  methods), so grep the Ruby tree for the name. Python keyword arguments
  (`scope=`, `db_shard=`) are Ruby keyword arguments (`scope:`, `db_shard:`).
- Some Python modules have a `.pyi` stub next to them (`store_queued`,
  `store_implementation`, `logger`). Update the stub when the signature changes.
- Some Python modules replace Ruby C extensions, which live under `openc3/ext/`
  (e.g. `python/openc3/packets/structure.py` ↔ `ext/openc3/ext/structure`).
- If you can't find an equivalent in Ruby, say so instead of skipping it
  silently.

# Sharding

Sharding bugs pass every local test: the default config has one Redis, one
ephemeral Redis, and one TSDB, and the test mocks return the same instance for
every shard. Code that reads db_shard 0 instead of the target's `db_shard`
only breaks in multi-shard Enterprise deployments.

Target data lives on the target's `db_shard`; everything else is on db_shard 0.
`Store.instance`, `EphemeralStore.instance`, and `QuestDBClient` methods default
to `db_shard: 0`, so pass `db_shard:` explicitly. When touching code that reads
or writes Redis, topics, or TSDB, follow the `sharding` skill
(`.agents/skills/sharding/SKILL.md`).

# Enterprise dependencies

COSMOS Enterprise (the `cosmos-enterprise` checkout next to this repo) builds on this code. `openc3enterprise` imports `openc3.utilities`, `models`, `topics`, `api`, `io`, and `environment`; check enterprise before renaming or changing the signature of anything public there (see Cross-Repo Changes in the root `AGENTS.md`).
