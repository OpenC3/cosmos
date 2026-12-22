# Ruby specs

```bash
cd openc3
bundle exec rake build                       # Compile C extensions (required first time)
bundle exec rspec spec/path/to/spec.rb:42    # Run a file or a specific line
```

Specs must pass RuboCop like other Ruby code: run `just lint-ruby <files>` from the repo root. Full rules are in `openc3/lib/AGENTS.md`.

If the fix also lands in the Python library, add the regression test to both the spec and the pytest file (`openc3/python/test`).
