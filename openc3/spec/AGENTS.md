# Ruby specs

```bash
cd openc3
bundle exec rake build                       # Compile C extensions (required first time)
bundle exec rspec spec/path/to/spec.rb:42    # Run a file or a specific line
```

Specs must pass RuboCop like other Ruby code: run `just lint-ruby <files>` from the repo root. Full rules are in `openc3/lib/AGENTS.md`.

A spec maps to a pytest file: `openc3/spec/<dir>/<name>_spec.rb` ↔ `openc3/python/test/<dir>/test_<name>.py`. Keep both in step when behavior changes.
