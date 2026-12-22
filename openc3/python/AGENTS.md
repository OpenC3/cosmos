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

# Tests

If a fix here also lands in the Ruby library, add the regression test to both
the pytest file (`test/`) and the spec (`openc3/spec`).
