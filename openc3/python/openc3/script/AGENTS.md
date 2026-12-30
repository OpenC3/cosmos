This directory is part of the public scripting API. When you add, remove, rename, or change a method here, follow the `scripting-api-docs` skill (`.agents/skills/scripting-api-docs/SKILL.md`) and update the docs in the same change.

# Docstrings and type hints

Ruff enforces docstrings and type hints here (see "Python docstrings and type hints" in `openc3/python/AGENTS.md`), but it can't check that they're accurate:

- COSMOS Enterprise's MCP server builds tool schemas from these signatures, so a wrong type breaks MCP clients, not just type checkers.
- Type `RAW`/`CONVERTED`/`FORMATTED` parameters with `ValueType` or `OverrideValueType` from `openc3/python/openc3/api/api_types.py`.
- Follow the existing modules in `openc3/python/openc3/api/` (e.g. `tlm_api.py`) for calling styles and `scope: str = OPENC3_SCOPE`.
- Deprecate a method with a `.. deprecated:: X.Y.Z` docstring directive (the version it was deprecated in, then an indented `Use x instead.`) and a `warnings.warn(..., FutureWarning, stacklevel=2)` call that delegates to the replacement. See `save_setting` in `settings_api.py`.
