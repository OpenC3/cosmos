---
name: fix-github-issue
description: Analyze and fix a GitHub issue, given its number or URL. Use when asked to fix, resolve, or work on a specific GitHub issue.
argument-hint: "<issue number or URL>"
disable-model-invocation: true
---

Analyze and fix the GitHub issue: $ARGUMENTS.

Follow these steps:

1. Use `gh issue view` to get the issue details
2. Understand the problem described in the issue
3. Check out the main branch
4. Create a new branch for the fix
5. Search the codebase for relevant files
6. Write a regression test that reproduces the bug, and confirm it fails
7. Implement the necessary changes to fix the issue
8. Run the tests and confirm the new test passes
9. Run the linting and type checks required by the AGENTS.md files for the code you changed

If the bug can't be reproduced in a unit test, say so and why in the PR description.

Use the GitHub CLI (`gh`) for all GitHub-related tasks.
