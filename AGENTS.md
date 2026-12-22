# AGENTS.md

Notes for coding agents working on floe widget, a macOS desktop widget for
[floe](https://github.com/thomassbooth/floe). Read [README.md](README.md) for
what it does and how to build it.

## Commits and releases

- Subject: one imperative sentence about what changes for the user, such as
  "Start agents from the widget". No prefixes like `feat:`, no trailing period.
- Body, when needed: plain prose on what the user sees now and why.
- Use a plain dash `-`, never an em dash.
- Do not add an agent as co-author.
- Merge pull requests by squashing, so each one lands on main as a single
  commit whose subject is the pull request's title.
- A pull request's title is its line in the release notes and the
  changelog, so write it like a commit subject. Label a fix `bug` to list
  it under Fixes, and a change users never see (a refactor, tests, tooling)
  `internal` to leave it out.
- A pull request's description says what the user sees now and why, then how
  it was tested. Put separate changes in separate pull requests, so each gets
  its own line.
- To release, set the version in `Info.plist`, merge that, and push a matching
  `v*` tag. The Release workflow publishes the GitHub release with GitHub's
  notes, then regenerates `CHANGELOG.md` from every release's notes and commits
  it to main. Never edit `CHANGELOG.md`; to fix an entry, edit the release's
  notes on GitHub and run the Changelog workflow from the Actions tab.
