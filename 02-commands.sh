# Helpers

# ---------------------------------------------------------------------------
# Git Worktree Helpers
# Layout assumption: ~/Projects/<repo>/<branch> (each branch is a worktree)
# ---------------------------------------------------------------------------

# _gwt_pick <prompt> <item1> <item2> ...
# Interactive picker: uses fzf if available, falls back to a numbered select menu.
function _gwt_pick() {
    local prompt="$1"; shift
    local items=("$@")
    if command -v fzf &>/dev/null; then
        printf '%s\n' "${items[@]}" | fzf --prompt="$prompt "
    else
        local i=1
        for item in "${items[@]}"; do
            echo "  $i) $item"
            ((i++))
        done
        echo -n "  pick (1-${#items[@]}): "
        read -r choice
        echo "${items[$choice]}"
    fi
}

# _gwt_find_anchor <repo-name>
# Returns the path to any worktree subdir inside ~/Projects/<repo>/ so we can
# run "git -C <anchor>" commands from outside the repo.
function _gwt_find_anchor() {
    local repo_dir="$HOME/Projects/$1"
    [ -d "$repo_dir" ] || { echo "Project '$1' not found in $HOME/Projects" >&2; return 1 }
    for d in "$repo_dir"/*/; do
        [ -e "$d/.git" ] && { echo "${d%/}"; return 0 }
    done
    echo "No git worktree found inside $repo_dir" >&2
    return 1
}

# proj - Navigate to a project (worktree-aware)
# Usage:
#   proj                    → $HOME/Projects
#   proj <repo>             → fzf-pick a worktree inside the repo
#   proj <repo> <worktree>  → jump directly to that worktree
function proj() {
    local project_name="$1"
    local worktree_name="$2"
    local project_dir="$HOME/Projects/$project_name"

    if [ -z "$project_name" ]; then
        cd "$HOME/Projects" || return 1
        return 0
    fi

    if [ ! -d "$project_dir" ]; then
        echo "Project $project_name not found in $HOME/Projects"
        return 1
    fi

    if [ -z "$worktree_name" ]; then
        local worktrees
        worktrees=($(find "$project_dir" -maxdepth 1 -mindepth 1 -type d -exec basename {} \;))
        if [ ${#worktrees[@]} -eq 0 ]; then
            cd "$project_dir" || return 1
            return 0
        fi
        local selected
        selected=$(_gwt_pick "worktree>" "${worktrees[@]}")
        [ -n "$selected" ] && cd "$project_dir/$selected" || return 0
        return 0
    fi

    if [ -d "$project_dir/$worktree_name" ]; then
        cd "$project_dir/$worktree_name" || return 1
    else
        echo "Worktree '$worktree_name' not found in $project_dir"
        return 1
    fi
}

_proj_completion() {
    local projects_dir="$HOME/Projects"
    if (( CURRENT == 2 )); then
        compadd -- $(find "$projects_dir" -maxdepth 1 -mindepth 1 -type d -exec basename {} \;)
    elif (( CURRENT == 3 )); then
        local repo_dir="$projects_dir/$words[2]"
        compadd -- $(find "$repo_dir" -maxdepth 1 -mindepth 1 -type d -exec basename {} \;)
    fi
}
compdef _proj_completion proj

# gwt-status - Show dirty/clean state of all worktrees
# Usage:
#   gwt-status           → uses current repo
#   gwt-status <repo>    → uses ~/Projects/<repo>
function gwt-status() {
    local anchor
    if [ -n "$1" ]; then
        anchor=$(_gwt_find_anchor "$1") || return 1
    else
        anchor="."
    fi

    git -C "$anchor" worktree list --porcelain \
        | awk '/^worktree/{path=$2} /^branch/{branch=$2; print path, branch}' \
        | while read -r path branch; do
            local status
            status=$(git -C "$path" status --short 2>/dev/null | wc -l | tr -d ' ')
            local label="${branch##refs/heads/}"
            printf "%-40s %s %s\n" "$label" "$path" \
                "$([ "$status" -gt 0 ] && echo "($status dirty)" || echo "(clean)")"
          done
}

_gwt_status_completion() {
    compadd -- $(find "$HOME/Projects" -maxdepth 1 -mindepth 1 -type d -exec basename {} \;)
}
compdef _gwt_status_completion gwt-status

# gwt-ls - List worktrees (overrides oh-my-zsh alias with repo-name support)
# Usage:
#   gwt-ls               → uses current repo
#   gwt-ls <repo>        → uses ~/Projects/<repo>
unalias gwtls 2>/dev/null
function gwt-ls() {
    local anchor
    if [ -n "$1" ]; then
        anchor=$(_gwt_find_anchor "$1") || return 1
    else
        anchor="."
    fi
    git -C "$anchor" worktree list
}

_gwt_ls_completion() {
    compadd -- $(find "$HOME/Projects" -maxdepth 1 -mindepth 1 -type d -exec basename {} \;)
}
compdef _gwt_ls_completion gwt-ls

# gwt-add - Create a worktree under ~/Projects/<repo>/<dir-name> and cd into it
# Handles three cases automatically:
#   - branch already exists locally   → git worktree add <path> <branch>
#   - branch exists only on remote    → git worktree add <path> -b <branch> origin/<branch>
#   - branch doesn't exist anywhere   → git worktree add <path> -b <branch> <base>
# Usage:
#   gwt-add <branch>                    new branch from main, or checkout existing
#   gwt-add <branch> <base>             new branch from <base> (ignored if branch already exists)
#   gwt-add <branch> <base> <dir-name>  use a custom directory name instead of the branch name
function gwt-add() {
    local branch="$1"
    local base="${2:-main}"
    local dirname="${3:-$branch}"
    [ -z "$branch" ] && { echo "Usage: gwt-add <branch> [base-branch] [dir-name]"; return 1 }

    local repo_root
    repo_root=$(git worktree list --porcelain | awk 'NR==1{print $2}')
    local wt_path
    wt_path="$(dirname "$repo_root")/$dirname"

    if git show-ref --verify --quiet "refs/heads/$branch"; then
        # Branch exists locally
        echo "Checking out existing local branch '$branch'"
        git worktree add "$wt_path" "$branch"
    elif git show-ref --verify --quiet "refs/remotes/origin/$branch"; then
        # Branch exists on remote only
        echo "Tracking remote branch 'origin/$branch'"
        git worktree add "$wt_path" -b "$branch" "origin/$branch"
    else
        # Brand new branch
        echo "Creating new branch '$branch' from '$base'"
        git worktree add "$wt_path" -b "$branch" "$base"
    fi && cd "$wt_path"
}

# Completion: arg 1 = existing local/remote branches or free-form new name
#             arg 2 = local branch for base (only shown when creating new)
#             arg 3 = optional custom directory name (defaults to branch name)
_gwt_add_completion() {
    if (( CURRENT == 2 )); then
        # Suggest local + remote branches as candidates (covers checkout existing case)
        compadd -- $(git branch --all --format='%(refname:short)' 2>/dev/null \
            | sed 's|^origin/||' | sort -u)
    elif (( CURRENT == 3 )); then
        compadd -- $(git branch --format='%(refname:short)' 2>/dev/null)
    fi
}
compdef _gwt_add_completion gwt-add

# gwt-switch - Switch to a worktree of the current repo
# Usage:
#   gwt-switch               → interactive picker
#   gwt-switch <branch>      → jump directly to that branch's worktree
function gwt-switch() {
    local repo_root
    repo_root=$(git worktree list --porcelain | awk 'NR==1{print $2}')
    local repo_dir
    repo_dir=$(dirname "$repo_root")

    if [ -n "$1" ]; then
        local wt_path="$repo_dir/$1"
        if [ -d "$wt_path" ]; then
            cd "$wt_path"
        else
            echo "Worktree '$1' not found in $repo_dir"
            return 1
        fi
        return 0
    fi

    local branches
    branches=($(git worktree list --porcelain | awk '/^branch/{print $2}' | sed 's|refs/heads/||'))
    local selected
    selected=$(_gwt_pick "switch worktree>" "${branches[@]}")
    [ -n "$selected" ] && cd "$repo_dir/$selected"
}

# Completion: arg 1 = existing worktree branches
_gwt_switch_completion() {
    if (( CURRENT == 2 )); then
        compadd -- $(git worktree list --porcelain \
            | awk '/^branch/{print $2}' \
            | sed 's|refs/heads/||' 2>/dev/null)
    fi
}
compdef _gwt_switch_completion gwt-switch

# gwt-kill - Remove a worktree and delete its branch
# Usage: gwt-kill [branch]   (omit to pick with fzf)
function gwt-kill() {
    local branch="$1"

    if [ -z "$branch" ]; then
        local current_branch
        current_branch=$(git symbolic-ref --short HEAD 2>/dev/null)
        local branches
        branches=($(git worktree list --porcelain \
            | awk '/^branch/{print $2}' \
            | sed 's|refs/heads/||' \
            | grep -v "^${current_branch}$"))
        branch=$(_gwt_pick "kill worktree>" "${branches[@]}")
    fi

    [ -z "$branch" ] && return 1

    local repo_root
    repo_root=$(git worktree list --porcelain | awk 'NR==1{print $2}')
    local wt_path
    wt_path="$(dirname "$repo_root")/$branch"

    echo "Removing worktree: $wt_path"
    git worktree remove "$wt_path" --force
    echo "Deleting branch: $branch"
    git branch -D "$branch"
}

# Completion: arg 1 = existing worktree branches (excluding current branch)
_gwt_kill_completion() {
    if (( CURRENT == 2 )); then
        local current_branch
        current_branch=$(git symbolic-ref --short HEAD 2>/dev/null)
        compadd -- $(git worktree list --porcelain \
            | awk '/^branch/{print $2}' \
            | sed 's|refs/heads/||' \
            | grep -v "^${current_branch}$" 2>/dev/null)
    fi
}
compdef _gwt_kill_completion gwt-kill

# gwt-fork - Create a new worktree branching off the current branch
# Usage: gwt-fork <new-branch>
function gwt-fork() {
    local branch="$1"
    [ -z "$branch" ] && { echo "Usage: gwt-fork <new-branch>"; return 1 }
    gwt-add "$branch" "$(git symbolic-ref --short HEAD)"
}

# Completion: gwt-fork takes a free-form new branch name (no suggestions)
_gwt_fork_completion() { }
compdef _gwt_fork_completion gwt-fork

# gwt-help - Print worktree command reference and example flows
function gwt-help() {
    echo ""
    echo "  Git Worktree Helpers"
    echo "  Layout: ~/Projects/<repo>/<branch>"
    echo ""
    echo "  Commands"
    echo "  ──────────────────────────────────────────────────────────────"
    echo "  proj <repo>                      fzf-pick a worktree and jump in"
    echo "  proj <repo> <branch>             jump directly to a worktree"
    echo "  gwt-ls  [repo]                   list worktrees (current repo or named)"
    echo "  gwt-status [repo]                dirty/clean state of all worktrees"
    echo "  gwt-add <branch> [base] [dir]    create worktree + cd (auto-detects existing branches)"
    echo "  gwt-switch                       fzf-switch between worktrees of current repo"
    echo "  gwt-kill [branch]                remove worktree + delete branch (fzf if omitted)"
    echo "  gwt-fork <branch>                new worktree branching off current HEAD"
    echo ""
    echo "  Flows"
    echo "  ──────────────────────────────────────────────────────────────"
    echo "  Start a new feature"
    echo "    proj partners                  # pick worktree via fzf"
    echo "    gwt-add feat/payments main     # create + cd into new worktree"
    echo ""
    echo "  Check out an existing / remote branch"
    echo "    gwt-add feat/payments          # auto-detects local or origin branch"
    echo ""
    echo "  Custom directory name"
    echo "    gwt-add feat/long-name main short  # worktree dir = short, branch = feat/long-name"
    echo ""
    echo "  Switch between open worktrees"
    echo "    gwt-switch                    # fzf picker, no stashing needed"
    echo ""
    echo "  Inspect any repo from anywhere"
    echo "    gwt-ls partners"
    echo "    gwt-status partners"
    echo ""
    echo "  Spike off current branch, keep it isolated"
    echo "    gwt-fork spike/experiment     # branches from current HEAD"
    echo "    gwt-kill spike/experiment     # removes worktree + branch when done"
    echo ""
    echo "  End-of-day cleanup"
    echo "    gwt-kill                      # fzf-pick which worktree to delete"
    echo ""
}

# Completion: gwt-help takes no arguments
_gwt_help_completion() { }
compdef _gwt_help_completion gwt-help

# Short aliases for gwt-* commands
alias g-st='gwt-status'
alias g-ls='gwt-ls'
alias g-add='gwt-add'
alias g-switch='gwt-switch'
alias g-kill='gwt-kill'
alias g-fork='gwt-fork'
alias g-help='gwt-help'

# zshupdate - Update oh-my-zsh and custom plugins
function zshupdate() {
	echo "Updating oh-my-zsh..."
	omz update

	local custom_plugins="$ZSH/custom/plugins"
	if [ -d "$custom_plugins" ]; then
		local plugins_updated=0
		for plugin in "$custom_plugins"/*; do
			if [ -d "$plugin" ] && [ -d "$plugin/.git" ]; then
				local plugin_name=$(basename "$plugin")
				echo "Updating custom plugin: $plugin_name..."
				(cd "$plugin" && git pull && echo "  ✓ $plugin_name updated") || echo "  ✗ Failed to update $plugin_name"
				((plugins_updated++))
			fi
		done
		if [ $plugins_updated -eq 0 ]; then
			echo "No custom plugins found to update."
		fi
	fi

	echo "Done!"
}