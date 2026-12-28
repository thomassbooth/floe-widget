# floe widget

A desktop widget for macOS that shows what the coding agents in
[floe](https://github.com/thomassbooth/floe) are doing: blocked on a
question, failed, done but not looked at yet, quiet, working or idle, and for
how long. The menu bar shows the same as counts, such as `? 1  ✓ 2  • 3`.

- Agents that need you come first, with what they are asking or why they failed.
- Each says which agent it is, such as claude or codex, and those that tell floe
  what they are doing have it below their name.
- A quiet agent's screen has stopped changing, and floe cannot tell whether it is
  done or waiting for an answer, so it has to be prompted in its window.
- Agents in more than one project are grouped by it, the project with the most
  urgent agent first. All worktrees of a repository are one project. This needs
  a floe that says where its agents run.
- An agent's subagents are listed below it, with a blocked one standing out. Of
  more than four, those at work and the latest to finish show.
- The agents of a job stand below its name, which says how many of its tasks are
  done: the leader first, then the others in the order of their tasks. Each says
  how far its task is where that says more than its own status: waiting for
  other tasks, being checked or reviewed, or stuck, with why. Click the name to
  hide or show them. An agent that gave others tasks by itself has them below it.
- In a job only what is yours counts. A done task is for its leader to read, so
  it has a green tick but is not counted, and an agent that asks its leader
  waits for that agent. A task that is stuck or stopped counts as failed, and
  so does a job whose check did not pass.
- A finished job is one line, with how much of it floe saw for itself, such as
  "3 of 8 shown, 5 on someone's word". It stays for as long as one of its
  windows is open.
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
  A command says where it would run if the agent's own window does not. Options
  marked "Only in its window" have to be picked there.
  An agent without Answer has to be answered in its window.
- An opened agent in a git repository also shows its branch, the lines it added
  and removed since it left the default branch, committed or not, and its pull
  request. Click the pull request to open it, or the lines to see the diff: on
  GitHub or, without a pull request, in a floe window.
- Once an opened agent's branch is merged and the agent has exited, its
  worktree is listed under the agents, to be removed with its local branch.
  This first checks again that it is merged, that all of it is committed and
  that no program is running in it. It never touches a main checkout or
  anything on GitHub.
- `+` starts an agent in a folder, or in a git worktree of a branch, with a
  prompt if you like. It runs with your login shell's environment.
- It sits on the desktop, behind your windows. Drag it by its header.
- The menu bar icon lists the agents too, in the same groups. It also hides the
  widget, keeps it on top of your windows instead, or opens it at login.

It needs macOS 14, floe 0.10.0 or newer, and Swift (Xcode or its Command Line
Tools) to build. With an older floe it cannot group agents, list their
subagents, show their branches or answer their questions. Failed and quiet
agents need floe 0.13.0, and jobs floe 0.26.0.

```sh
make install   # build it, replace the old one in ~/Applications and open it
make test
```

It looks for `floe` in Homebrew's and other usual places, then on `PATH`. Set
`FLOE_WIDGET_BIN` to use another. It must be the same build as the running
floe server.

An agent's branch needs a floe that reports where its agents work, and pull
requests need [`gh`](https://cli.github.com), signed in. The widget works
without either.
# floe-widget
