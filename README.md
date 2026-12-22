# floe widget

A desktop widget for macOS that shows what the coding agents in
[floe](https://github.com/thomassbooth/floe) are doing: blocked on a
question, done but not looked at yet, working or idle, and for how long.
The menu bar shows the same as counts, such as `? 1  ✓ 2  • 3`.

- Agents that need you come first, with what they are asking.
- Agents in more than one project are grouped by it, the project with the most
  urgent agent first. All worktrees of a repository are one project. This needs
  a floe that says where its agents run.
- An agent's subagents are listed below it, with a blocked one standing out. Of
  more than four, those at work and the latest to finish show.
- Rows keep their places while you move the pointer over them, so that you click
  what you meant to.
- Click one to go to its window. If no terminal is showing its session, the
  one you used last switches to it. A new terminal opens only when floe is not
  showing in any. In WezTerm its tab comes to the front too.
- The arrow beside an agent opens the end of its screen, kept current, and a
  field to prompt it. Return sends and Shift-Return starts a new line.
- Answer opens what a blocked agent asks, with its options as buttons and a
  field where a typed answer will do. One click answers a single choice; more
  choices or questions go together with the Answer button at the end. An answer
  only ever goes to the question you saw, and floe says so if that has changed.
  An agent without Answer has to be answered in its window.
- `+` starts an agent in a folder, or in a git worktree of a branch, with a
  prompt if you like. It runs with your login shell's environment.
- It sits on the desktop, behind your windows. Drag it by its header.
- The menu bar icon lists the agents too, in the same groups. It also hides the
  widget, keeps it on top of your windows instead, or opens it at login.

It needs macOS 14, a `floe` whose `focus-window` has `--json` (and that has
`agent answer`, to answer questions), and Swift (Xcode or its Command Line
Tools) to build:

```sh
make install   # build it, replace the old one in ~/Applications and open it
make test
```

It looks for `floe` in Homebrew's and other usual places, then on `PATH`. Set
`FLOE_WIDGET_BIN` to use another. It must be the same build as the running
floe server.
# floe-widget
