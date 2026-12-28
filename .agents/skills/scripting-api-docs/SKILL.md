---
name: scripting-api-docs
description: Keep the hand-written scripting API docs in step when changing COSMOS scripting API methods. Use when adding, removing, renaming, or changing the parameters, return value, or behavior of a method in openc3/lib/openc3/api, openc3/lib/openc3/script, openc3/python/openc3/api, or openc3/python/openc3/script, or when editing docs/guides/scripting-api.md.
---

# Scripting API docs

The scripting API is the public interface users call from scripts, tools, and
microservices. It is defined in:

- `openc3/lib/openc3/api/*_api.rb` (methods registered in `WHITELIST`) and `openc3/lib/openc3/script/*.rb`
- `openc3/python/openc3/api/` and `openc3/python/openc3/script/`

When you add, remove, rename, or change the parameters, return value, or
behavior of one of these methods, update `docs.openc3.com/docs/guides/scripting-api.md`
(hand-written, not generated) and, where it covers the behavior,
`docs.openc3.com/docs/guides/script-writing.md`, in the same change.

Each method in `scripting-api.md` has its own `###` heading with:

- A `Since X.Y.Z` badge. For a new method, write the version as the placeholder
  `_Coming Soon_`, never a version number:
  `<span class="badge badge--secondary since-heading">Since _Coming Soon_</span>`.
  `scripts/release/openc3_set_versions.rb` replaces it with the release version
  on a production release. The same placeholder works for `since:` in the
  `openc3/data/config/*.yaml` files.
- Python and Ruby syntax tabs, a parameter table, and Python and Ruby example tabs.

Removed or deprecated methods go in the migration table near the top of the
file.

Check the examples from `docs.openc3.com/`:

```bash
python check_doc_code_examples.py <file>
```
