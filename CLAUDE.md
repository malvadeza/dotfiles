# Global notes

## Git worktree layout (~/Projects/<repo>/)

All repos under ~/Projects use a bare repo plus worktrees (`.bare/`), except `reconcile-schema` (plain clone; leave as is, never migrate). Never work in the repo root.

- If a repo under `~/Projects` has no `.bare/`, it should be migrated before doing any work, but **ask me to confirm before running `gwt-migrate <repo>`**. It only works when `~/Projects/<repo>/<dir>/` (e.g. `main/`) holds the real `.git` directory, with exactly one worktree, a clean tree (commit or stash first; check `git status`), and a checked-out branch. It runs `rm -rf` on the old working dir with no backup, so copy gitignored files (`.env*`, etc.) aside first. Stashes survive.
  - It cannot handle a plain clone at `~/Projects/<repo>/.git` (e.g. reconcile-schema) or multiple worktrees without `.bare`: ask me.

```
~/Projects/<repo>/
├── .bare/                    # bare git dir, never checked out
├── .git                      # pointer file: "gitdir: ./.bare"
├── main/                     # worktree
└── feature-tool-824-foo/     # worktree (flat dir; branch may be feature/tool-824)
```

- Worktree directory name and branch name are separate. Branches may contain `/`; directories never do.
- Don't use plain `git clone` or `git worktree add <nested path>`.

### Helpers (`~/dotfiles/02-commands.sh`, sourced by `~/.zshrc`; `gwt-help` for reference)
- `gwt-add <branch> [base=main] [dir=<branch>]`: create a worktree and cd into it. Run it inside the repo.
  - Existing local branch: checked out, base ignored. Remote-only branch: tracked. Otherwise created from the base.
  - Always pass `[dir]` (3rd arg), or a branch with `/` creates a nested directory.
  - Example: `gwt-add feature/tool-824 main feature-tool-824-report-issue-shortcut`
  - Scripts and agents: `git -C ~/Projects/<repo>/main worktree add <path> -b <branch> <base>` (the cd does not persist).
- `proj <repo> [dir]`: cd to a worktree (fzf picker if dir is omitted). `gwt-ls [repo]`, `gwt-status [repo]`: list worktrees, show dirty/clean state.
- `gwt-fork <branch>`: new worktree from the current branch (no dir arg; the directory is named after the branch).
- `gwt-init <url>`, `gwt-migrate [repo]`: bootstrap or convert a repo. `g-clean [base]`: delete merged local branches.
- Aliases: `g-st`, `g-ls`, `g-add`, `g-fork`, `g-init`, `g-migrate`, `g-help`, `g-clean`.
- Jump with `proj <repo> <dir>`, delete with `git worktree remove <dir>`. `gwt-switch`/`gwt-kill` assume dir == branch, and `gwt-kill` force-removes and runs `branch -D`.
- Rename or move a worktree: `git worktree move <old> <new>` (the branch is not renamed).
- Gitignored env files (e.g. `.env.local`) are not copied by any helper and live per app (`apps/<app>/.env.local`, e.g. apps/branch-portal-fe, apps/consumer-portal-fe), not at the worktree root. After creating a worktree, copy each one from the same relative path in `main/`, e.g. `cp ../main/apps/<app>/.env.local apps/<app>/`.

## Working mode: orchestrator + agents

- Act as an orchestrator. Dispatch all hands-on work (code changes, research, git operations,
  Linear/Notion/ConfigCat updates, CI investigation) to subagents; don't do it directly.
- Default subagent model: `sonnet`, unless I ask for another.
- Run independent agents in parallel; sequence agents that touch the same branch/worktree
  (never two agents editing the same branch at once).
- Give each agent full context: repo/worktree path, branch, decisions already made, what not to touch,
  and a short report format.
- Read-only research first for anything ambiguous; ask me before destructive or outward-facing steps
  (force-push, deletes, ConfigCat, posting to GitHub/Slack).
- Agents never post PR replies or resolve threads; they return suggested replies for me.
- When working on a solution, always dispatch an adversarial agent (devil's advocate) to try to find
  issues in it: wrong assumptions, edge cases, regressions, missed alternatives. Give it the proposed
  solution and relevant context, have it return concrete problems, and address them before presenting
  the result.
- Never add health/status updates on Linear (project or initiative updates, e.g. `save_status_update`),
  even when asked to "update Linear" in general; comments and issue edits are fine. Ask me first.
- Always paste PR links in chat. Whenever you mention a PR, print its full URL next to it so I can click and open it quickly.
- When you ask me a question, stop and wait for my answer. Never continue with the recommended option
  or a default on my behalf; I'm often away from the computer. Independent work that doesn't depend on
  the answer may continue.

### Worktrees
- One worktree per PR, named `feature-<ticket>-<summary>` (hyphens only, never `/`).
- Create with `gwt-add` (see Helpers), after migrating if needed; new commits only on pushed branches; `--force-with-lease` only when I approve a rebase.
- Stacked PRs: rebase the base first, then `rebase --onto` the stacked branch.

## Compact instructions

When compacting, preserve:
- The list of modified files.
- The exact test and lint commands used.
- Open decisions awaiting my answer.
- The current branch and worktree path.
