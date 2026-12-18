# Git worktree helpers
#
# Layout: ~/Projects/<repo>/
#   .bare/   bare git dir, never checked out
#   .git     pointer file ("gitdir: ./.bare")
#   <dir>/   one directory per worktree
#
# The directory name and the branch name are separate things: branch
# feature/tool-824 can live in dir feature-tool-824-foo. Directories never
# contain "/". Commands that take a branch or a dir resolve the real path from
# `git worktree list`, they never assume dir == branch.
#
# `gwt-help` prints the command reference.

# ---------------------------------------------------------------------------
# Private helpers
# ---------------------------------------------------------------------------

# _gwt_pick <prompt> <item1> <item2> ...
# Prints the chosen item. fzf if available, numbered menu otherwise.
# Returns 1 on cancel or invalid input.
function _gwt_pick() {
    local prompt="$1"; shift
    local -a items=("$@")
    local item choice out i=1

    (( ${#items} )) || return 1

    if command -v fzf >/dev/null 2>&1; then
        out=$(printf '%s\n' "${items[@]}" | fzf --prompt="$prompt ") || return 1
        [[ -n "$out" ]] || return 1
        print -r -- "$out"
        return 0
    fi

    for item in "${items[@]}"; do
        print -u2 -r -- "  $i) $item"
        (( i++ ))
    done
    printf '  pick (1-%s): ' "${#items}" >&2
    read -r choice || return 1
    if [[ "$choice" != <-> ]] || (( choice < 1 || choice > ${#items} )); then
        echo "Invalid choice: '$choice'" >&2
        return 1
    fi
    print -r -- "${items[$choice]}"
}

# _gwt_confirm <question>: ask y/N on stderr, read the answer from stdin.
function _gwt_confirm() {
    local answer
    printf '%s [y/N] ' "$1" >&2
    read -r answer || return 1
    [[ "$answer" == [yY] || "$answer" == [yY][eE][sS] ]]
}

# _gwt_repos: names of the repos under ~/Projects (dirs with .bare or .git at
# the root, or a plain clone one level down).
function _gwt_repos() {
    local d s
    for d in "$HOME/Projects"/*(N/); do
        if [[ -e "$d/.bare" || -e "$d/.git" ]]; then
            print -r -- "${d:t}"
            continue
        fi
        for s in "$d"/*(N/); do
            [[ -e "$s/.git" ]] && { print -r -- "${d:t}"; break; }
        done
    done
}

# _gwt_migratable_repos: repos gwt-migrate can handle (no .bare/.git at the
# root, a real .git directory one level down).
function _gwt_migratable_repos() {
    local d s
    for d in "$HOME/Projects"/*(N/); do
        [[ -e "$d/.bare" || -e "$d/.git" ]] && continue
        for s in "$d"/*(N/); do
            [[ -d "$s/.git" ]] && { print -r -- "${d:t}"; break; }
        done
    done
}

# _gwt_worktrees [anchor]: one "<path><TAB><branch>" line per worktree of the
# repo at anchor (default: current dir). The bare entry is skipped; branch is
# empty for a detached HEAD.
function _gwt_worktrees() {
    local line wt_path="" wt_branch="" is_bare=0
    git -C "${1:-.}" worktree list --porcelain 2>/dev/null | while IFS= read -r line; do
        case "$line" in
            "worktree "*) wt_path="${line#worktree }"; wt_branch=""; is_bare=0 ;;
            "branch "*) wt_branch="${line#branch refs/heads/}" ;;
            bare) is_bare=1 ;;
            "")
                [[ -n "$wt_path" && "$is_bare" -eq 0 ]] && printf '%s\t%s\n' "$wt_path" "$wt_branch"
                wt_path=""
                ;;
        esac
    done
}

# _gwt_repo_dir: the repo directory (parent of .bare, or of the main
# checkout) for the current directory. Fails outside a git repo.
function _gwt_repo_dir() {
    local first
    first=$(git worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')
    [[ -n "$first" ]] || return 1
    print -r -- "${first:h}"
}

# _gwt_require_repo [anchor]: error out unless anchor (default: cwd) is in a git repo.
function _gwt_require_repo() {
    git -C "${1:-.}" rev-parse --git-dir >/dev/null 2>&1 && return 0
    echo "Not inside a git repo." >&2
    return 1
}

# _gwt_find_anchor <repo-name>: a path inside ~/Projects/<repo> that git can
# run in (the repo dir for bare layouts, else the first checkout subdir).
function _gwt_find_anchor() {
    local repo_dir="$HOME/Projects/$1" d
    [[ -d "$repo_dir" ]] || { echo "Project '$1' not found in $HOME/Projects" >&2; return 1; }
    if [[ -e "$repo_dir/.bare" || -e "$repo_dir/.git" ]]; then
        print -r -- "$repo_dir"
        return 0
    fi
    for d in "$repo_dir"/*(N/); do
        [[ -e "$d/.git" ]] && { print -r -- "${d%/}"; return 0; }
    done
    echo "No git worktree found inside $repo_dir" >&2
    return 1
}

# _gwt_wt_dirs <repo>: worktree directory names of ~/Projects/<repo>.
function _gwt_wt_dirs() {
    local repo_dir="$HOME/Projects/$1" wt_path wt_branch d
    if [[ -e "$repo_dir/.bare" ]]; then
        _gwt_worktrees "$repo_dir" | while IFS=$'\t' read -r wt_path wt_branch; do
            print -r -- "${wt_path:t}"
        done
    else
        for d in "$repo_dir"/*(N/); do
            [[ "${d:t}" == _* ]] || print -r -- "${d:t}"
        done
    fi
}

# _gwt_default_branch: default branch of the current repo (origin/HEAD, else
# the HEAD of the bare repo). Fails when it cannot be told.
function _gwt_default_branch() {
    local b common
    b=$(git symbolic-ref --short -q refs/remotes/origin/HEAD 2>/dev/null)
    if [[ -n "$b" ]]; then
        print -r -- "${b#origin/}"
        return 0
    fi
    common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 1
    if [[ "$(git --git-dir="$common" rev-parse --is-bare-repository 2>/dev/null)" == true ]]; then
        git --git-dir="$common" symbolic-ref --short -q HEAD
        return
    fi
    return 1
}

# Shared completers
function _gwt_complete_repos() {
    local -a repos
    repos=("${(@f)$(_gwt_repos)}")
    repos=("${(@)repos:#}")
    (( ${#repos} )) && compadd -a repos
    return 0
}

function _gwt_complete_migrate_repos() {
    local -a repos
    repos=("${(@f)$(_gwt_migratable_repos)}")
    repos=("${(@)repos:#}")
    (( ${#repos} )) && compadd -a repos
    return 0
}

function _gwt_complete_none() { return 0; }

# Worktree branches (and optionally dirs) of the current repo.
function _gwt_complete_wt_branches() {
    local -a names
    local wt_path wt_branch
    while IFS=$'\t' read -r wt_path wt_branch; do
        [[ -n "$wt_branch" ]] && names+=("$wt_branch")
    done < <(_gwt_worktrees)
    (( ${#names} )) && compadd -a names
    return 0
}

function _gwt_complete_wt_names() {
    local -a names
    local wt_path wt_branch
    while IFS=$'\t' read -r wt_path wt_branch; do
        [[ -n "$wt_branch" ]] && names+=("$wt_branch")
        names+=("${wt_path:t}")
    done < <(_gwt_worktrees)
    (( ${#names} )) && compadd -a names
    return 0
}

# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------

# gwt-init - Bootstrap a project: bare clone in .bare + worktree of the default branch.
# Usage: gwt-init <url> [dir]   (dir defaults to the repo name)
function gwt-init() {
    local url="$1"
    [[ -z "$url" ]] && { echo "Usage: gwt-init <repo-url> [dir]" >&2; return 1; }

    local repo_name="${${url%/}:t}"
    repo_name="${repo_name%.git}"
    local dir_name="${2:-$repo_name}"
    [[ -n "$dir_name" && "$dir_name" != */* && "$dir_name" != .* ]] || { echo "Invalid directory name: '$dir_name'" >&2; return 1; }
    local repo_dir="$HOME/Projects/$dir_name"

    [[ -e "$repo_dir" ]] && { echo "Directory already exists: $repo_dir" >&2; return 1; }

    echo "Cloning bare repo into $repo_dir/.bare"
    mkdir -p "$HOME/Projects" && mkdir "$repo_dir" || return 1

    # repo_dir was created by this run, so it is safe to remove it on failure.
    git clone --bare "$url" "$repo_dir/.bare" || { rm -rf "$repo_dir"; return 1; }

    local default_branch
    default_branch=$(git --git-dir="$repo_dir/.bare" symbolic-ref --short -q HEAD)
    default_branch="${default_branch:-main}"

    {
        echo "gitdir: ./.bare" > "$repo_dir/.git" &&
        git -C "$repo_dir" config remote.origin.fetch "+refs/heads/*:refs/remotes/origin/*" &&
        git -C "$repo_dir" fetch origin &&
        _gwt_drop_stale_heads "$repo_dir" "$default_branch"
    } || { echo "gwt-init failed, removing $repo_dir" >&2; rm -rf "$repo_dir"; return 1; }

    local wt_dir="${default_branch//\//-}"
    echo "Creating worktree for default branch '$default_branch'"
    {
        git -C "$repo_dir" worktree add "$repo_dir/$wt_dir" "$default_branch" &&
        git -C "$repo_dir/$wt_dir" branch --set-upstream-to="origin/$default_branch" "$default_branch"
    } || {
        echo "gwt-init failed, removing $repo_dir" >&2
        rm -rf "$repo_dir"
        return 1
    }
    cd "$repo_dir/$wt_dir"
}

# _gwt_drop_stale_heads <repo-dir> <keep-branch>
# `git clone --bare` copies every remote branch to a local head; keep only the
# default branch (the others are available as origin/<branch>).
function _gwt_drop_stale_heads() {
    local ref
    git -C "$1" for-each-ref --format='%(refname)' refs/heads | while IFS= read -r ref; do
        [[ "$ref" == "refs/heads/$2" ]] || git -C "$1" update-ref -d "$ref"
    done
    return 0
}

# gwt-migrate - Convert a plain clone (~/Projects/<repo>/<dir>/.git) to the bare layout.
# Needs exactly one worktree and a clean tree (remove extra worktrees with
# `git worktree remove <dir>` first, then re-add them with gwt-add afterwards).
# Deletes the old working dir, so it lists gitignored files and asks first.
# Usage: gwt-migrate [repo]   (omit to use the repo of the current directory)
function gwt-migrate() {
    local repo_name="$1" repo_dir anchor="" d

    if [[ -n "$repo_name" ]]; then
        repo_dir="$HOME/Projects/$repo_name"
    else
        local top
        top=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "Not inside a git repo. Usage: gwt-migrate [repo]" >&2; return 1; }
        anchor="${top:A}"
        repo_dir="${anchor:h}"
    fi

    [[ -d "$repo_dir" ]] || { echo "Repo dir not found: $repo_dir" >&2; return 1; }
    repo_dir="${repo_dir:A}"
    repo_name="${repo_dir:t}"

    if [[ "$repo_name" == reconcile-schema || "${anchor:t}" == reconcile-schema ]]; then
        echo "reconcile-schema is a plain clone on purpose and must never be migrated." >&2
        return 1
    fi
    if [[ "${repo_dir:h}" != "${HOME:A}/Projects" || "$repo_name" == .* ]]; then
        echo "Refusing: $repo_dir is not a direct child of ${HOME:A}/Projects." >&2
        return 1
    fi
    [[ -e "$repo_dir/.bare" ]] && { echo "$repo_name already uses the bare-repo layout." >&2; return 1; }
    [[ -e "$repo_dir/.git" ]] && { echo "$repo_name is a plain clone at the repo root; gwt-migrate only handles ~/Projects/<repo>/<dir>/.git." >&2; return 1; }

    if [[ -z "$anchor" ]]; then
        for d in "$repo_dir"/*(N/); do
            [[ -d "$d/.git" ]] && { anchor="${d%/}"; break; }
        done
    fi
    [[ -n "$anchor" && -d "$anchor/.git" ]] || { echo "Could not find the primary clone (real .git dir) inside $repo_dir" >&2; return 1; }
    [[ "${anchor:h}" == "$repo_dir" ]] || { echo "Refusing: '$anchor' is not directly inside $repo_dir." >&2; return 1; }

    local worktree_count
    worktree_count=$(git -C "$anchor" worktree list --porcelain | grep -c '^worktree ')
    if (( worktree_count > 1 )); then
        echo "Found $worktree_count worktrees. gwt-migrate only supports migrating with a single worktree open." >&2
        echo "Remove the others first with 'git worktree remove <dir>', then re-add them with gwt-add after migrating." >&2
        git -C "$anchor" worktree list >&2
        return 1
    fi

    if [[ -n "$(git -C "$anchor" submodule status 2>/dev/null)" ]]; then
        echo "'${anchor:t}' has submodules. Repos with submodules must be migrated by hand." >&2
        return 1
    fi

    if [[ -n "$(git -C "$anchor" status --porcelain --untracked-files=all --ignore-submodules=none 2>/dev/null)" ]]; then
        echo "'${anchor:t}' is dirty. Commit or stash changes before migrating." >&2
        return 1
    fi

    local anchor_name="${anchor:t}" anchor_branch
    anchor_branch=$(git -C "$anchor" symbolic-ref --short HEAD 2>/dev/null)
    [[ -z "$anchor_branch" ]] && { echo "'$anchor_name' is in detached HEAD state. Checkout a branch first." >&2; return 1; }

    echo "Migrating $repo_name to the bare-repo layout (worktree: $anchor_name, branch: $anchor_branch)"

    local -a ignored
    ignored=("${(@f)$(git -C "$anchor" status --ignored=matching --untracked-files=all --porcelain 2>/dev/null | sed -n 's/^!! //p')}")
    ignored=("${(@)ignored:#}")
    if (( ${#ignored} )); then
        echo "These gitignored files will be DELETED with '$anchor' (copy them aside first if you need them):" >&2
        printf '  %s\n' "${ignored[@]}" >&2
    fi
    _gwt_confirm "Delete the old working dir '$anchor' and convert $repo_name?" || { echo "Aborted." >&2; return 1; }

    # All validation is done above; from here on the steps mutate the disk.
    local was_inside=0
    [[ "${PWD:A}" == "$anchor" || "${PWD:A}" == "$anchor"/* ]] && was_inside=1
    mv "$anchor/.git" "$repo_dir/.bare" &&
    git --git-dir="$repo_dir/.bare" config core.bare true &&
    echo "gitdir: ./.bare" > "$repo_dir/.git" &&
    rm -rf "$anchor" || {
        echo "gwt-migrate failed part-way; inspect $repo_dir (.bare may already hold the git dir)." >&2
        return 1
    }
    git -C "$repo_dir" worktree add "$anchor_name" "$anchor_branch" || {
        echo "gwt-migrate: the old working dir was removed but the worktree could not be re-created. Recover with:" >&2
        echo "  git -C \"$repo_dir\" worktree add \"$anchor_name\" \"$anchor_branch\"" >&2
        return 1
    }

    (( was_inside )) && cd "$repo_dir/$anchor_name"

    git --git-dir="$repo_dir/.bare" remote set-head origin -a >/dev/null 2>&1 ||
        echo "Warning: could not set origin/HEAD (no network or remote); run: git --git-dir=\"$repo_dir/.bare\" remote set-head origin -a" >&2

    echo "Done. $repo_name now uses ~/Projects/$repo_name/.bare + worktrees."
}

# ---------------------------------------------------------------------------
# Navigation
# ---------------------------------------------------------------------------

# proj - Navigate to a project (worktree-aware)
#   proj                → ~/Projects
#   proj <repo>         → pick a worktree of the repo
#   proj <repo> <dir>   → jump directly to that worktree directory
function proj() {
    local project_name="$1" dir_name="$2"
    local project_dir="$HOME/Projects/$project_name"

    if [[ -z "$project_name" ]]; then
        cd "$HOME/Projects" || return 1
        return 0
    fi

    if [[ ! -d "$project_dir" ]]; then
        echo "Project $project_name not found in $HOME/Projects" >&2
        return 1
    fi

    if [[ -z "$dir_name" ]]; then
        local -a dirs
        dirs=("${(@f)$(_gwt_wt_dirs "$project_name")}")
        dirs=("${(@)dirs:#}")
        if (( ${#dirs} == 0 )); then
            cd "$project_dir" || return 1
            return 0
        fi
        local selected
        selected=$(_gwt_pick "worktree>" "${dirs[@]}") || return 1
        cd "$project_dir/$selected" || return 1
        return 0
    fi

    if [[ -d "$project_dir/$dir_name" ]]; then
        cd "$project_dir/$dir_name" || return 1
    else
        echo "Worktree '$dir_name' not found in $project_dir" >&2
        return 1
    fi
}

function _proj_completion() {
    local -a dirs
    if (( CURRENT == 2 )); then
        _gwt_complete_repos
    elif (( CURRENT == 3 )); then
        dirs=("${(@f)$(_gwt_wt_dirs "$words[2]")}")
        dirs=("${(@)dirs:#}")
        (( ${#dirs} )) && compadd -a dirs
    fi
    return 0
}

# gwt-switch - cd to a worktree of the current repo
#   gwt-switch           → pick (shows branch and path)
#   gwt-switch <name>    → branch name or worktree directory name
function gwt-switch() {
    _gwt_require_repo || return 1

    local wt_path wt_branch
    if [[ -n "$1" ]]; then
        local target=""
        while IFS=$'\t' read -r wt_path wt_branch; do
            if [[ "$wt_branch" == "$1" ]]; then
                target="$wt_path"
                break
            fi
            [[ -z "$target" && "${wt_path:t}" == "$1" ]] && target="$wt_path"
        done < <(_gwt_worktrees)
        [[ -n "$target" ]] || { echo "No worktree with branch or directory '$1' in this repo." >&2; return 1; }
        cd "$target"
        return
    fi

    local -A paths
    local -a items
    local label
    while IFS=$'\t' read -r wt_path wt_branch; do
        label="$(printf '%-40s %s' "${wt_branch:-(detached)}" "$wt_path")"
        paths[$label]="$wt_path"
        items+=("$label")
    done < <(_gwt_worktrees)
    (( ${#items} )) || { echo "No worktrees found." >&2; return 1; }

    local selected
    selected=$(_gwt_pick "switch worktree>" "${items[@]}") || return 1
    cd "${paths[$selected]}"
}

# gwt-ls - List worktrees (the oh-my-zsh alias is `gwtls`, no clash)
#   gwt-ls [repo]   → current repo, or ~/Projects/<repo>
function gwt-ls() {
    local anchor="."
    if [[ -n "$1" ]]; then
        anchor=$(_gwt_find_anchor "$1") || return 1
    fi
    _gwt_require_repo "$anchor" || return 1
    git -C "$anchor" worktree list
}

# gwt-status - Dirty/clean state of all worktrees
#   gwt-status [repo]   → current repo, or ~/Projects/<repo>
function gwt-status() {
    local anchor="."
    local wt_path wt_branch dirty
    if [[ -n "$1" ]]; then
        anchor=$(_gwt_find_anchor "$1") || return 1
    fi
    _gwt_require_repo "$anchor" || return 1

    while IFS=$'\t' read -r wt_path wt_branch; do
        dirty=$(git -C "$wt_path" status --short 2>/dev/null | wc -l | tr -d ' ')
        printf '%-40s %s %s\n' "${wt_branch:-(detached)}" "$wt_path" \
            "$( (( dirty > 0 )) && echo "($dirty dirty)" || echo "(clean)" )"
    done < <(_gwt_worktrees "$anchor")
}

# ---------------------------------------------------------------------------
# Lifecycle
# ---------------------------------------------------------------------------

# gwt-add - Create a worktree next to the others and cd into it
#   - branch exists locally   → checked out (base ignored)
#   - branch only on origin   → tracked
#   - otherwise               → created from <base>
# Usage: gwt-add <branch> [base=main] [dir=<branch with / replaced by ->]
function gwt-add() {
    local branch="$1"
    local base="${2:-main}"
    local dir_name="${3:-${branch//\//-}}"
    [[ -z "$branch" ]] && { echo "Usage: gwt-add <branch> [base-branch] [dir]" >&2; return 1; }
    [[ "$dir_name" == */* ]] && { echo "dir must not contain '/': $dir_name" >&2; return 1; }

    local repo_dir wt_path
    repo_dir=$(_gwt_repo_dir) || { echo "Not inside a git repo." >&2; return 1; }
    wt_path="$repo_dir/$dir_name"
    [[ -e "$wt_path" ]] && { echo "Path already exists: $wt_path" >&2; return 1; }

    if git show-ref --verify --quiet "refs/heads/$branch"; then
        echo "Checking out existing local branch '$branch'"
        git worktree add "$wt_path" "$branch" || return 1
    elif git show-ref --verify --quiet "refs/remotes/origin/$branch"; then
        echo "Tracking remote branch 'origin/$branch'"
        git worktree add -b "$branch" "$wt_path" "origin/$branch" || return 1
    else
        local start="$base"
        if ! git rev-parse --verify --quiet "refs/heads/$base" >/dev/null; then
            if git rev-parse --verify --quiet "refs/remotes/origin/$base" >/dev/null; then
                start="origin/$base"
            elif ! git rev-parse --verify --quiet "$base^{commit}" >/dev/null; then
                echo "Base '$base' not found locally or on origin." >&2
                return 1
            fi
        fi
        echo "Creating new branch '$branch' from '$start'"
        git worktree add --no-track -b "$branch" "$wt_path" "$start" || return 1
    fi
    cd "$wt_path"
}

# gwt-fork - New worktree branching off the current branch (or the current
# commit when HEAD is detached)
# Usage: gwt-fork <new-branch> [dir]
function gwt-fork() {
    local branch="$1"
    [[ -z "$branch" ]] && { echo "Usage: gwt-fork <new-branch> [dir]" >&2; return 1; }
    _gwt_require_repo || return 1

    local base
    base=$(git symbolic-ref --short -q HEAD) || base=$(git rev-parse --verify HEAD) || return 1
    gwt-add "$branch" "$base" ${2:+"$2"}
}

# gwt-kill - Remove a worktree and delete its branch (asks first)
# Usage: gwt-kill [--force] [branch]   (omit branch to pick)
#   --force  remove a dirty worktree and delete an unmerged branch
function gwt-kill() {
    local force=0 branch=""
    while (( $# )); do
        case "$1" in
            --force|-f) force=1 ;;
            -*) echo "Usage: gwt-kill [--force] [branch]" >&2; return 1 ;;
            *) [[ -n "$branch" ]] && { echo "Usage: gwt-kill [--force] [branch]" >&2; return 1; }; branch="$1" ;;
        esac
        shift
    done
    _gwt_require_repo || return 1

    local default_branch current_branch wt_path wt_branch
    default_branch=$(_gwt_default_branch)
    current_branch=$(git symbolic-ref --short -q HEAD 2>/dev/null)

    if [[ -z "$branch" ]]; then
        local -a candidates
        while IFS=$'\t' read -r wt_path wt_branch; do
            [[ -z "$wt_branch" || "$wt_branch" == main || "$wt_branch" == master ]] && continue
            [[ "$wt_branch" == "$default_branch" || "$wt_branch" == "$current_branch" ]] && continue
            candidates+=("$wt_branch")
        done < <(_gwt_worktrees)
        (( ${#candidates} )) || { echo "No removable worktrees." >&2; return 1; }
        branch=$(_gwt_pick "kill worktree>" "${candidates[@]}") || return 1
    fi

    if [[ "$branch" == main || "$branch" == master || "$branch" == "$default_branch" ]]; then
        echo "Refusing to remove '$branch' (main/master/default branch)." >&2
        return 1
    fi

    local target=""
    while IFS=$'\t' read -r wt_path wt_branch; do
        [[ "$wt_branch" == "$branch" ]] && { target="$wt_path"; break; }
    done < <(_gwt_worktrees)
    [[ -n "$target" ]] || { echo "No worktree with branch '$branch' in this repo." >&2; return 1; }

    if [[ "${PWD:A}" == "${target:A}" || "${PWD:A}" == "${target:A}"/* ]]; then
        echo "You are inside '$target'. cd elsewhere (e.g. gwt-switch) first." >&2
        return 1
    fi

    echo "Worktree: $target" >&2
    echo "Branch:   $branch" >&2
    (( force )) && echo "Mode:     --force (dirty worktree and unmerged branch will be discarded)" >&2
    _gwt_confirm "Remove this worktree and delete the branch?" || { echo "Aborted." >&2; return 1; }

    if (( force )); then
        git worktree remove --force "$target" || return 1
    else
        git worktree remove "$target" || return 1
    fi

    if (( force )); then
        git branch -D "$branch" || return 1
    elif ! git branch -d "$branch"; then
        echo "Worktree removed, branch '$branch' kept (not fully merged). Force it with: git branch -D $branch" >&2
        return 1
    fi
}

# git-clean-merged lives in 02-commands.sh.

# ---------------------------------------------------------------------------
# Help
# ---------------------------------------------------------------------------

# gwt-help - Print worktree command reference and example flows
function gwt-help() {
    cat <<'EOF'

  Git Worktree Helpers
  Layout: ~/Projects/<repo>/.bare (bare git dir) + ~/Projects/<repo>/<dir> worktrees
  <dir> and the branch are separate: branch feature/tool-824 can live in dir
  feature-tool-824-foo. Dirs never contain "/".

  Commands                                                      alias
  ──────────────────────────────────────────────────────────────────────
  gwt-init <url> [dir]               bare clone + default-branch worktree   g-init
  gwt-migrate [repo]                 plain clone -> bare layout (asks first) g-migrate
  proj [repo [dir]]                  cd to ~/Projects, or pick/jump to a worktree
  gwt-switch [branch|dir]            cd to a worktree of this repo (picker)  g-switch
  gwt-ls [repo]                      list worktrees                          g-ls
  gwt-status [repo]                  dirty/clean state of all worktrees      g-st
  gwt-add <branch> [base=main] [dir] new worktree + cd; dir defaults to the
                                     branch with "/" replaced by "-"         g-add
  gwt-fork <branch> [dir]            worktree branching off the current
                                     branch (or commit when detached)        g-fork
  gwt-kill [--force] [branch]        remove worktree + delete branch         g-kill
  git-clean-merged [base=main]       delete local branches merged into base  g-clean
  gwt-help                           this help                               g-help

  gwt-kill shows the worktree path and branch and asks y/N. It refuses main,
  master and the default branch, runs `git worktree remove <path>` and then
  `git branch -d`. If the branch is not fully merged it is kept and the
  message says how to force it. --force adds --force to the worktree remove
  and uses `branch -D`.

  Flows
  ──────────────────────────────────────────────────────────────────────
  Bootstrap a brand-new project
    gwt-init git@github.com:org/partners.git   # bare clone + main/ worktree

  Start a new feature (dir feature-tool-824-report-issue)
    proj partners
    gwt-add feature/tool-824 main feature-tool-824-report-issue

  Check out an existing / remote branch (dir feature-payments)
    gwt-add feature/payments

  Switch between open worktrees
    gwt-switch feature/payments      # by branch
    gwt-switch feature-payments      # by dir

  Inspect any repo from anywhere
    gwt-ls partners
    gwt-status partners

  Spike off the current branch, keep it isolated
    gwt-fork spike/experiment        # dir spike-experiment
    gwt-kill spike/experiment        # asks, removes worktree + branch

  Clean up merged branches
    git-clean-merged                 # skips branches checked out in a worktree

EOF
}

# ---------------------------------------------------------------------------
# Aliases and completions
# ---------------------------------------------------------------------------

alias g-st='gwt-status'
alias g-ls='gwt-ls'
alias g-add='gwt-add'
alias g-switch='gwt-switch'
alias g-kill='gwt-kill'
alias g-fork='gwt-fork'
alias g-help='gwt-help'
alias g-init='gwt-init'
alias g-migrate='gwt-migrate'

function _gwt_add_completion() {
    local -a names
    if (( CURRENT == 2 )); then
        names=("${(@f)$(git branch --all --format='%(refname:short)' 2>/dev/null | sed -e 's|^origin/||' -e '/^origin$/d' | sort -u)}")
    elif (( CURRENT == 3 )); then
        names=("${(@f)$(git branch --format='%(refname:short)' 2>/dev/null)}")
    fi
    names=("${(@)names:#}")
    (( ${#names} )) && compadd -a names
    return 0
}

if (( $+functions[compdef] )); then
    compdef _proj_completion proj
    compdef _gwt_complete_repos gwt-ls gwt-status
    compdef _gwt_complete_migrate_repos gwt-migrate
    compdef _gwt_complete_none gwt-init gwt-fork gwt-help
    compdef _gwt_complete_wt_names gwt-switch
    compdef _gwt_complete_wt_branches gwt-kill
    compdef _gwt_add_completion gwt-add
fi
