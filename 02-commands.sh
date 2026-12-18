# Helpers
# (git worktree helpers live in 05-worktrees.sh)

# ---------------------------------------------------------------------------
# Git Cleanup Helpers
# ---------------------------------------------------------------------------

# git-clean-merged - Delete local branches already merged into a base branch.
# Branches checked out in any worktree are skipped.
# Usage: git-clean-merged [base-branch]   (defaults to main)
function git-clean-merged() {
    local base="${1:-main}"
    local branch
    local -a candidates branches
    local -A checked_out

    git rev-parse --git-dir >/dev/null 2>&1 || { echo "Not inside a git repo." >&2; return 1; }
    git rev-parse --verify --quiet "refs/heads/$base" >/dev/null || { echo "Base branch '$base' not found." >&2; return 1; }

    for branch in "${(@f)$(git worktree list --porcelain | sed -n 's|^branch refs/heads/||p')}"; do
        [[ -n "$branch" ]] && checked_out[$branch]=1
    done

    candidates=("${(@f)$(git branch --merged "$base" --format='%(refname:lstrip=2)')}")
    for branch in "${candidates[@]}"; do
        [[ -z "$branch" || "$branch" == "("* || "$branch" == "$base" ]] && continue
        [[ -n "${checked_out[$branch]}" ]] && continue
        branches+=("$branch")
    done

    if (( ${#branches} == 0 )); then
        echo "No merged branches to delete."
        return 0
    fi

    echo "Deleting branches merged into '$base':"
    printf '  %s\n' "${branches[@]}"
    git branch -d "${branches[@]}"
}

function _git_clean_merged_completion() {
    local -a names
    names=("${(@f)$(git branch --format='%(refname:lstrip=2)' 2>/dev/null)}")
    names=("${(@)names:#}")
    (( ${#names} )) && compadd -a names
    return 0
}
(( $+functions[compdef] )) && compdef _git_clean_merged_completion git-clean-merged

alias g-clean='git-clean-merged'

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
