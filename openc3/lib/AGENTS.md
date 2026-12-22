# Ruby (openc3 gem)

```bash
cd openc3
bundle install
bundle exec rake build                       # Compile C extensions (required first time)
bundle exec rspec spec/path/to/spec.rb:42    # Run a file or a specific line
```

# Ruby style

- RuboCop, configured in `.rubocop.yml`.
- RuboCop must pass for any Ruby code you write, specs included, before you commit. Run it from the repo root on the files you touched:
  ```bash
  just lint-ruby <files>
  ```
  New files must pass with no offenses. In existing files, no line you added or changed may produce an offense. Offenses that were already there on lines you didn't touch don't block your change. `just lint-ruby-fix <files>` applies the safe corrections.

The same RuboCop rules apply to the Rails APIs (`openc3-cosmos-cmd-tlm-api`, `openc3-cosmos-script-runner-api`), specs in `openc3/spec`, and any other Ruby you write.

# Tests

If a fix here also lands in the Python library, add the regression test to both
the spec (`openc3/spec`) and the pytest file (`openc3/python/test`).
