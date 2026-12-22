# floe widget

A desktop widget for macOS that shows what the coding agents in
[floe](https://github.com/thomassbooth/floe) are doing: blocked on a
question, done but not looked at yet, working or idle, and for how long.
The menu bar shows the same as counts, such as `? 1  ✓ 2  • 3`.

- Agents that need you come first, with what they are asking.
- Click one to go to its window. If no terminal is showing its session, the
  one you used last switches to it. A new terminal opens only when floe is not
  showing in any. In WezTerm its tab comes to the front too.
- It sits on the desktop, behind your windows. Drag it by its header.
- The menu bar icon hides it, keeps it on top of your windows instead, or
  opens it at login.

It needs macOS 14, a `floe` whose `focus-window` has `--json`, and Swift (Xcode or its Command Line
Tools) to build:

```sh
make install   # build it and copy it to ~/Applications
make test
```

It looks for `floe` in Homebrew's and other usual places, then on `PATH`. Set
`FLOE_WIDGET_BIN` to use another. It must be the same build as the running
floe server.
# floe-widget
