# Ruby specs

```bash
cd openc3
bundle exec rake build                       # Compile C extensions (required first time)
bundle exec rspec spec/path/to/spec.rb:42    # Run a file or a specific line
```

Specs you write must pass RuboCop; see `openc3/lib/AGENTS.md`.

When behavior changes, follow the `ruby-python-parity` skill (`.agents/skills/ruby-python-parity/SKILL.md`) to keep the matching pytest file in step.

When testing code that reads or writes Redis, topics, or TSDB, follow the `sharding` skill (`.agents/skills/sharding/SKILL.md`). Put the target on a nonzero `db_shard`: a test that only uses shard 0 proves nothing about sharding.
