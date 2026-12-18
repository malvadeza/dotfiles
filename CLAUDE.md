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

### Helpers (`~/dotfiles/05-worktrees.sh`, sourced by `~/.zshrc`; `gwt-help` for reference)
- `gwt-add <branch> [base=main] [dir=<branch with / replaced by ->]`: create a worktree and cd into it. Run it inside the repo.
  - Existing local branch: checked out, base ignored. Remote-only branch: tracked. Otherwise created from the base.
  - The dir defaults to the branch name with every `/` replaced by `-`; pass `[dir]` (3rd arg) for a custom name.
  - Example: `gwt-add feature/tool-824 main feature-tool-824-report-issue-shortcut`
  - Scripts and agents: `git -C ~/Projects/<repo>/main worktree add <path> -b <branch> <base>` (the cd does not persist).
- `proj <repo> [dir]`: cd to a worktree (fzf picker if dir is omitted). `gwt-ls [repo]`, `gwt-status [repo]`: list worktrees, show dirty/clean state.
- `gwt-fork <branch> [dir]`: new worktree from the current branch (or the current commit when HEAD is detached).
- `gwt-init <url> [dir]`, `gwt-migrate [repo]`: bootstrap or convert a repo (`gwt-migrate` lists gitignored files and asks before deleting; it refuses `reconcile-schema`). `g-clean [base]`: delete merged local branches (skips branches checked out in a worktree).
- Aliases: `g-st`, `g-ls`, `g-add`, `g-switch`, `g-kill`, `g-fork`, `g-init`, `g-migrate`, `g-help`, `g-clean`.
- Jump with `proj <repo> <dir>` or `gwt-switch [branch|dir]`, delete with `git worktree remove <dir>` or `gwt-kill [--force] [branch]`. `gwt-switch`/`gwt-kill` resolve the path from `git worktree list` (no dir == branch assumption); `gwt-kill` asks for confirmation, refuses main/master/the default branch, and only force-removes and runs `branch -D` with `--force`.
- Rename or move a worktree: `git worktree move <old> <new>` (the branch is not renamed).
- Gitignored env files (e.g. `.env.local`) are not copied by any helper and live per app (`apps/<app>/.env.local`, e.g. apps/branch-portal-fe, apps/consumer-portal-fe), not at the worktree root. After creating a worktree, copy each one from the same relative path in `main/`, e.g. `cp ../main/apps/<app>/.env.local apps/<app>/`.

## Specs and planning (`_specs/`)

Planning docs live outside git in a two-level hierarchy. Nothing in `_specs/` is ever committed.

- `~/Projects/_specs/` (root): start planning here for anything new, especially when it's unclear which repos are involved or it spans several. One kebab-case folder per initiative, `README.md` as its entry point; no global numbering, no status folders. Loose shared files: `CONVENTIONS.md` (spec anatomy, evidence tags), `PITCH.md`, `ROADMAP.md` (sequencing, estimates, dated items).
- `~/Projects/<repo>/_specs/` (sibling of `.bare/` and `main/`): once the target repo is clear and before work starts there, move the folder from the root into the repo's `_specs/` and leave a pointer in the root README.
- If something already exists in a repo `_specs/`, keep it there; never duplicate it in the root, only point to it.
- The root `~/Projects/_specs/README.md` is the single index: root initiatives (status table), pointers to moved items, and every folder in every repo `_specs/`. Keep it current whenever you create, move, rename, finish or delete a spec folder anywhere, and run `~/Projects/_specs/tools/check-index.sh` afterwards (it must exit 0).
- When moving a spec, rewrite hard-coded paths (`~/Projects/_specs/...`) inside it and in anything pointing at it.

## Working mode: orchestrator + agents

- Act as an orchestrator. Dispatch all hands-on work (code changes, research, git operations,
  Linear/Notion/ConfigCat updates, CI investigation) to subagents; don't do it directly.
- Pick the subagent model by role, according to the model this session runs on, unless I ask for a
  specific one. Always pass `model` explicitly on every Agent call. A subagent is never above this
  session's model: the same model or a lower tier only (tiers, high to low: `fable`, `opus`,
  `sonnet`, `haiku`). That is a limit, not a role: use the models the layouts below name. Never use
  `fork` unless I ask (a fork always runs on this session's model and inherits its context).
  - Session on Fable: Fable orchestrates and does the deep thinking. `opus` researches and does the
    first round of thinking (analysis, root cause, options and trade-offs), then hands its findings
    and reasoning back for Fable to think further and decide. `sonnet` executes and finds single
    facts; anything that needs several sources joined or an explanation of why is research and goes
    to `opus`. `haiku` does tooling.
  - Session on Opus: Opus orchestrates and does the thinking (analysis, root cause, trade-offs,
    planning) in the main session; that is not hands-on work under the first bullet. `sonnet`
    executes and finds, including gathering the facts for research. `haiku` does tooling. If the
    thinking needs more source material, send a `haiku` (web) or `sonnet` (codebase) agent for it
    instead of fetching it directly.
  - Session on Sonnet: Sonnet orchestrates and thinks in the main session, `sonnet` executes and
    finds, `haiku` does tooling.
  - Executing: code changes, git operations, Linear/Notion/ConfigCat updates. Finding: locating and
    reporting facts in the codebase (where is X, what calls Y, what does this config say), CI log
    triage.
  - Tooling: running scripts and commands, web search, trivial or mechanical edits.
  - Haiku web-search agents return raw material only: URLs, titles, dates and verbatim quoted
    passages, no conclusions. That goes to the thinking model to analyse: an `opus` agent on Fable
    (it may fetch the URLs itself), the main session otherwise. A single-fact lookup with a cited URL
    can come straight back.
  - The adversarial agent is always a separate agent, never the main session reviewing its own
    solution: `opus`, or this session's model when that is a lower tier.
  - When unsure which tier fits, use `sonnet`, or this session's model if that is lower.
  - Final synthesis and what I'm shown stay with the main session.
- Run independent agents in parallel; sequence agents that touch the same branch/worktree
  (never two agents editing the same branch at once).
- Give each agent full context: repo/worktree path, branch, decisions already made, what not to touch,
  and a short report format.
- Read-only research first for anything ambiguous; ask me before destructive or outward-facing steps
  (force-push, deletes, ConfigCat, posting to GitHub/Slack).
- Exploration and research are evidence-based; agents never assume. Every fact must be backed by
  something the agent actually read or ran (file path and line, command output, URL, ticket).
  Anything not checked is reported as **unverified**, with what would confirm it; no guessing to
  fill gaps. Inferences and recommendations are allowed but must be labelled as such and name the
  facts they rest on. Put this requirement in the prompt of every exploration, research and
  adversarial-review agent, and never present an unverified claim to me as a fact.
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
