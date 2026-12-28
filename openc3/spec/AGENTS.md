# Ruby specs

```bash
cd openc3
bundle exec rake build                       # Compile C extensions (required first time)
bundle exec rspec spec/path/to/spec.rb:42    # Run a file or a specific line
```

Specs must pass RuboCop like other Ruby code: run `just lint-ruby <files>` from the repo root. Full rules are in `openc3/lib/AGENTS.md`.

When behavior changes, follow the `ruby-python-parity` skill (`.agents/skills/ruby-python-parity/SKILL.md`) to keep the matching pytest file in step.
