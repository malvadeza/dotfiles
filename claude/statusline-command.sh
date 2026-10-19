#!/usr/bin/env bash
# Claude Code multi-line status line
# Line 1: Model | effort (always shown, "none" if unavailable) | context bar
#         (green 0-30% / yellow 31-70% / red 70-100% zones) + " NN%" label
#         (used_percentage, the single source for bar and label) - used/max
#         (current context: current_usage input + cache creation + cache read,
#         over context_window_size; derived from the % if current_usage is
#         null) | Σ session total | cost | duration
#         Legend: Σ = session total (uncached input + cache creation + output)
#         summed over the unique assistant messages of the session transcript
#         (transcript_path), deduped by message.id keeping the LAST usage seen
#         (streamed entries repeat an id). cache_read_input_tokens are EXCLUDED
#         since they re-count the whole context every turn; to include them,
#         edit the one-line SIGMA_EXPR below. Computed incrementally with a
#         per-session cache in ~/.claude/cache (byte offset + per-id values).
#         Missing/unreadable transcript => "Σ 0". used/max is what the % is
#         based on.
# Line 2: repo | -lines removed (red) / +lines added (green) | branch
#         (always shown, "-" placeholder) | worktree (always shown, "-"
#         placeholder) | PR #123 (only shown when an open PR exists)
# Line 3: [language badge] pwd (badge based on marker files in repo root;
#         omitted if no recognized language marker is found)

input=$(cat)

# --- colors ---
RESET="\033[0m"
BOLD="\033[1m"
GREEN="\033[32m"
YELLOW="\033[33m"
RED="\033[31m"
CYAN="\033[36m"
BLUE="\033[34m"
MAGENTA="\033[35m"
GRAY="\033[90m"

# Vivid zone colors used for the *filled* portion of the context bar.
# NOTE: two previous approaches to distinguishing filled vs. unfilled both
# failed because they relied on subtle color differences that collapsed
# together in Claude Code's terminal rendering (first 256-color shades of
# the same hue, then bright-vs-normal tiers of the same hue). Rather than
# rely on any color contrast at all for the fill/empty distinction, the bar
# now uses two different GLYPHS -- a solid block for filled, a hollow block
# for unfilled -- with the unfilled glyph always rendered in plain gray.
# The shape difference guarantees visible contrast regardless of how any
# given terminal renders ANSI colors.
GREEN_VIVID="\033[38;5;70m"
GREEN="\033[38;5;28m"
YELLOW_VIVID="\033[38;5;178m"
YELLOW_TRUE="\033[38;5;136m"
RED_VIVID="\033[38;5;166m"
RED="\033[38;5;130m"
CYAN_VIVID="\033[96m"
BLUE_VIVID="\033[94m"
MAGENTA_VIVID="\033[95m"

BLOCK_FILLED="█"
BLOCK_EMPTY="░"

# --- extract fields ---
# Every jq call below is wrapped so a parsing hiccup on any single field
# (missing key, unexpected type, etc.) can never abort the whole script or
# leak a jq error message into the rendered status line -- worst case the
# field just falls back to empty/0, exactly like a normal missing-optional-
# field case.
model_name=$(printf '%s' "$input" | jq -r '.model.display_name // "Claude"' 2>/dev/null)
[ -z "$model_name" ] && model_name="Claude"

# Defensive: `.effort` is only present when the current model supports
# reasoning effort (e.g. Haiku typically won't have one), so it being absent
# is expected/normal, not an error. `try/catch` also guards against the rare
# case where `.effort` shows up as a bare string instead of the documented
# `{level: ...}` shape. The effort segment always shows on line 1 -- when
# there's no effort level available we display the literal word "none"
# rather than hiding the segment.
effort_level=$(printf '%s' "$input" | jq -r 'try (.effort.level // (.effort | select(type == "string")) // empty) catch empty' 2>/dev/null)
if [ -z "$effort_level" ] || [ "$effort_level" = "null" ]; then
  effort_level="none"
fi

used_pct=$(printf '%s' "$input" | jq -r '.context_window.used_percentage // empty' 2>/dev/null)
# Used-context numerator for the pct fallback and the used/max fraction:
# current_usage input + cache creation + cache read (what used_percentage is
# based on); null/missing parts count as 0, empty if current_usage is absent.
ctx_input=$(printf '%s' "$input" | jq -r 'try (.context_window.current_usage | if type == "object" then ([.input_tokens, .cache_creation_input_tokens, .cache_read_input_tokens] | map(numbers) | add // 0 | floor) else empty end) catch empty' 2>/dev/null)
ctx_max=$(printf '%s' "$input" | jq -r '.context_window.context_window_size // 0' 2>/dev/null)
transcript_path=$(printf '%s' "$input" | jq -r '.transcript_path // empty' 2>/dev/null)
session_id=$(printf '%s' "$input" | jq -r '.session_id // empty' 2>/dev/null)

# Σ definition: per-message tokens counted in the session total (jq expression
# on message.usage). Add `+ (.cache_read_input_tokens // 0)` to include reads.
SIGMA_EXPR='(.input_tokens // 0) + (.cache_creation_input_tokens // 0) + (.output_tokens // 0)'

# Session total from the transcript, incremental. Cache file (per session):
#   line 1: "<byte offset>|<inode>|<SIGMA_EXPR>"  (any mismatch => recompute)
#   rest:   "<message id>\t<tokens>" (last usage seen per id)
# Only complete (newline-terminated) lines are consumed; malformed lines and
# lines without usage are skipped. Any failure degrades to 0, never an error.
# Runs in a subshell so its EXIT trap (temp dir cleanup) never touches the
# script's own traps; a SIGKILL can still leave a .sigma.* dir (pruned later).
compute_session_tokens() (
  local tp="$1" key cdir cfile size ino off=0 cino cexpr hdr tmp chunk csize consumed partial wd snap fresh=0
  [ -n "$tp" ] && [ -r "$tp" ] && [ -f "$tp" ] || { echo 0; return; }
  key="${session_id:-$(basename "$tp" .jsonl)}"
  key=$(printf '%s' "$key" | tr -c 'A-Za-z0-9_-' '_')
  cdir="$HOME/.claude/cache"
  mkdir -p "$cdir" 2>/dev/null || { echo 0; return; }
  cfile="$cdir/statusline-sigma-$key"
  size=$(wc -c < "$tp" 2>/dev/null | tr -d ' ')
  ino=$(stat -f %i "$tp" 2>/dev/null || stat -c %i "$tp" 2>/dev/null)
  wd=$(mktemp -d "$cdir/.sigma.XXXXXX" 2>/dev/null) || { echo 0; return; }
  trap 'rm -rf "$wd"' EXIT
  trap 'exit 1' HUP INT TERM
  tmp="$wd/new.cache"; chunk="$wd/chunk"; snap="$wd/snap"

  # Snapshot the cache once (mv replaces the inode, so one cp is consistent);
  # header and body both come from this single copy.
  if [ -r "$cfile" ]; then cp "$cfile" "$snap" 2>/dev/null || : > "$snap"; else fresh=1; : > "$snap"; fi
  if [ -s "$snap" ]; then
    hdr=$(head -n 1 "$snap" 2>/dev/null)
    off=${hdr%%|*}; cexpr=${hdr#*|}; cino=${cexpr%%|*}; cexpr=${cexpr#*|}
    case "$off" in ''|*[!0-9]*) off=0 ;; esac
    if [ "$cino" != "$ino" ] || [ "$cexpr" != "$SIGMA_EXPR" ] || [ "$off" -gt "$size" ]; then
      off=0
    fi
  fi
  if [ "$off" -eq 0 ]; then : > "$wd/old"; else tail -n +2 "$snap" > "$wd/old" 2>/dev/null; fi

  # Read the new bytes (snapshot up to $size), drop a trailing partial line.
  tail -c +"$((off + 1))" "$tp" 2>/dev/null | head -c "$((size - off))" > "$chunk"
  csize=$(wc -c < "$chunk" | tr -d ' ')
  consumed=$csize
  if [ "$csize" -gt 0 ] && [ "$(tail -c 1 "$chunk" | od -An -c | tr -d ' ')" != '\n' ]; then
    partial=$(tail -n 1 "$chunk" | wc -c | tr -d ' ')
    consumed=$((csize - partial))
  fi

  head -c "$consumed" "$chunk" | grep -F '"output_tokens"' | jq -R -r --arg o "$off" "
    fromjson? | select(.type == \"assistant\" and (.message.usage | type) == \"object\")
    | [(.message.id // .requestId // (\"n\" + \$o + \"_\" + (input_line_number | tostring))),
       (.message.usage | ($SIGMA_EXPR))] | @tsv" 2>/dev/null > "$wd/new"

  # Merge old + new (last wins per id), write cache, emit total.
  cat "$wd/old" "$wd/new" | awk -F'\t' -v hdr="$((off + consumed))|$ino|$SIGMA_EXPR" -v out="$tmp" '
    NF >= 2 && $2 ~ /^[0-9]+$/ { if (!($1 in v)) ord[++n] = $1; v[$1] = $2 }
    END {
      print hdr > out
      for (i = 1; i <= n; i++) { print ord[i] "\t" v[ord[i]] > out; t += v[ord[i]] }
      printf "%d\n", t
    }'
  mv -f "$tmp" "$cfile" 2>/dev/null
  # Prune stale caches/temp dirs only on the first refresh of a session.
  if [ "$fresh" -eq 1 ]; then
    find "$cdir" -maxdepth 1 -name 'statusline-sigma-*' ! -name "statusline-sigma-$key" -mtime +14 -delete 2>/dev/null
    find "$cdir" -maxdepth 1 -type d -name '.sigma.*' ! -path "$wd" -mmin +60 -exec rm -rf {} + 2>/dev/null
  fi
)
session_tokens=$(compute_session_tokens "$transcript_path" 2>/dev/null)
case "$session_tokens" in ''|*[!0-9]*) session_tokens=0 ;; esac

cost_usd=$(printf '%s' "$input" | jq -r '.cost.total_cost_usd // empty' 2>/dev/null)
session_duration_ms=$(printf '%s' "$input" | jq -r '.cost.total_duration_ms // empty' 2>/dev/null)
lines_added=$(printf '%s' "$input" | jq -r '.cost.total_lines_added // 0' 2>/dev/null)
lines_removed=$(printf '%s' "$input" | jq -r '.cost.total_lines_removed // 0' 2>/dev/null)

worktree_name=$(printf '%s' "$input" | jq -r '.worktree.name // .workspace.git_worktree // empty' 2>/dev/null)
repo_name=$(printf '%s' "$input" | jq -r '.workspace.repo.name // empty' 2>/dev/null)
cwd=$(printf '%s' "$input" | jq -r '.workspace.current_dir // .cwd // empty' 2>/dev/null)
[ -z "$cwd" ] && cwd="$PWD"

# PR badge for the current branch, if one exists -- shown only when present.
pr_number=$(printf '%s' "$input" | jq -r '.pr.number // empty' 2>/dev/null)
pr_review_state=$(printf '%s' "$input" | jq -r '.pr.review_state // empty' 2>/dev/null)

# --- helper: format token counts like 12.3k ---
format_tokens() {
  local n="$1"
  if [ -z "$n" ] || [ "$n" = "null" ]; then
    printf '0'
    return
  fi
  if [ "$n" -ge 1000000 ] 2>/dev/null; then
    awk -v n="$n" 'BEGIN { printf "%.1fM", n/1000000 }'
  elif [ "$n" -ge 1000 ] 2>/dev/null; then
    awk -v n="$n" 'BEGIN { printf "%.1fk", n/1000 }'
  else
    printf '%s' "$n"
  fi
}

# Keep ctx_max numeric (jq may yield a non-integer); then settle the numerator:
# current_usage sum, else round(pct * window / 100), else 0.
ctx_max=${ctx_max%%.*}
case "$ctx_max" in ''|*[!0-9]*) ctx_max=0 ;; esac
ctx_used="$ctx_input"
if [ -z "$ctx_used" ]; then
  ctx_used=$(awk -v p="$used_pct" -v cm="$ctx_max" 'BEGIN {
    if (p != "" && p != "null" && (cm + 0) > 0) printf "%d", int((p + 0) * cm / 100 + 0.5)
    else print 0
  }')
fi
ctx_input_fmt=$(format_tokens "$ctx_used")
ctx_max_fmt=$(format_tokens "$ctx_max")
session_tokens_fmt=$(format_tokens "$session_tokens")

# --- helper: print $1 copies of character $2 (pure bash, no printf/sed
# pipeline so it can't be tripped up by locale or multi-byte UTF-8 handling
# quirks) ---
repeat_char() {
  local count="$1" ch="$2" out=""
  local i
  for (( i = 0; i < count; i++ )); do
    out="${out}${ch}"
  done
  printf '%s' "$out"
}

# --- build 3-zone context bar (green 0-30%, yellow 31-70%, red 70-100%) ---
# Wide bar (40 blocks) with a built-in zone preview: every position along
# the bar is colored according to the threshold zone IT falls in (not just
# the overall current-usage zone), so the green/yellow/red boundaries are
# always visible at a glance, even before usage reaches them.
#   - Filled positions (pos < filled): solid block (█) in that position's
#     VIVID zone color -- as usage crosses from green into yellow into red,
#     the filled portion visibly changes color zone by zone.
#   - Unfilled positions: hollow block (░) in that position's MUTED
#     (normal-tier) zone color -- a preview of the upcoming zone colors.
# The solid-vs-hollow glyph is still what guarantees filled/unfilled are
# distinguishable even if colors don't render distinctly on some terminals;
# the per-position zone coloring is a bonus visual reference on top of that.
bar_width=40
green_blocks=$(( bar_width * 30 / 100 ))   # 0-30%
yellow_blocks=$(( bar_width * 40 / 100 ))  # 31-70%
# remaining blocks (70-100%) are the red zone

# Use awk (not bash suffix-stripping) to robustly coerce the usage percentage
# to a clamped integer 0-100, regardless of decimal precision/formatting
# quirks. If `context_window.used_percentage` itself isn't provided but we do
# have raw token counts, fall back to computing the percentage ourselves
# instead of just giving up -- this covers any variant of the payload that
# omits the pre-calculated percentage while still including the raw numbers.
pct_int=$(awk -v p="$used_pct" -v ti="$ctx_input" -v cm="$ctx_max" 'BEGIN {
  if (p != "" && p != "null") {
    pi = int(p + 0)
  } else if (cm != "" && cm != "null" && (cm + 0) > 0 && ti != "" && ti != "null") {
    pi = int((ti + 0) / (cm + 0) * 100)
  } else {
    print -1
    exit
  }
  if (pi < 0) pi = 0
  if (pi > 100) pi = 100
  print pi
}')

pct_int=${pct_int:--1}
if [ "$pct_int" -ge 0 ] 2>/dev/null; then
  filled=$(( pct_int * bar_width / 100 ))
  [ "$filled" -gt "$bar_width" ] && filled=$bar_width
  [ "$filled" -lt 0 ] && filled=0

  bar=""
  for (( pos = 0; pos < bar_width; pos++ )); do
    if [ "$pos" -lt "$green_blocks" ]; then
      zone_vivid="$GREEN_VIVID"
      zone_muted="$GREEN"
    elif [ "$pos" -lt "$(( green_blocks + yellow_blocks ))" ]; then
      zone_vivid="$YELLOW_VIVID"
      zone_muted="$YELLOW_TRUE"
    else
      zone_vivid="$RED_VIVID"
      zone_muted="$RED"
    fi

    if [ "$pos" -lt "$filled" ]; then
      bar="${bar}${zone_vivid}${BLOCK_FILLED}"
    else
      bar="${bar}${zone_muted}${BLOCK_EMPTY}"
    fi
  done
  bar="${bar}${RESET}"
  pct_label=" ${pct_int}%"
else
  bar="${GRAY}$(repeat_char "$bar_width" "$BLOCK_EMPTY")${RESET}"
  pct_label=""
fi

# --- cost ---
if [ -n "$cost_usd" ] && [ "$cost_usd" != "null" ]; then
  cost_fmt=$(awk -v c="$cost_usd" 'BEGIN { printf "$%.2f", c }')
else
  cost_fmt="\$0.00"
fi

# --- session duration ---
# Converts total_duration_ms to a compact human-readable string:
#   >= 1h  → "Xh Ym"
#   >= 1m  → "Ym Zs"
#   < 1m   → "Zs"
if [ -n "$session_duration_ms" ] && [ "$session_duration_ms" != "null" ]; then
  session_duration_fmt=$(awk -v ms="$session_duration_ms" 'BEGIN {
    total_s = int(ms / 1000)
    h = int(total_s / 3600)
    m = int((total_s % 3600) / 60)
    s = total_s % 60
    if (h > 0)      printf "%dh %dm", h, m
    else if (m > 0) printf "%dm %ds", m, s
    else            printf "%ds", s
  }')
else
  session_duration_fmt=""
fi

# --- git branch (skip optional locks, run in target dir) ---
branch=""
git_top=""
if command -v git >/dev/null 2>&1; then
  branch=$(git --no-optional-locks -C "$cwd" branch --show-current 2>/dev/null)
  git_top=$(git --no-optional-locks -C "$cwd" rev-parse --show-toplevel 2>/dev/null)
fi

# --- language/environment badge, based on marker files in the repo root
# (falls back to cwd if not in a git repo). First match wins. ---
lang_root="${git_top:-$cwd}"
lang_badge=""
if [ -f "$lang_root/package.json" ]; then
  lang_badge="Node"
elif [ -f "$lang_root/go.mod" ]; then
  lang_badge="Go"
elif [ -f "$lang_root/Cargo.toml" ]; then
  lang_badge="Rust"
elif [ -f "$lang_root/pyproject.toml" ] || [ -f "$lang_root/requirements.txt" ] || [ -f "$lang_root/setup.py" ]; then
  lang_badge="Python"
elif [ -f "$lang_root/Gemfile" ]; then
  lang_badge="Ruby"
elif [ -f "$lang_root/Package.swift" ] || [ -f "$lang_root/.swift-version" ]; then
  lang_badge="Swift"
elif [ -f "$lang_root/composer.json" ]; then
  lang_badge="PHP"
elif [ -f "$lang_root/pom.xml" ] || [ -f "$lang_root/build.gradle" ] || [ -f "$lang_root/build.gradle.kts" ]; then
  lang_badge="Java"
fi

# --- line 1: model | effort | context bar - size/max | cost ---
# effort_level always shows (defaults to "none" above when unavailable).
line1="${BOLD}${model_name}${RESET} ${GRAY}|${RESET} ${MAGENTA_VIVID}${effort_level}${RESET}"
line1="${line1} ${GRAY}|${RESET} ${bar}${pct_label} ${GRAY}-${RESET} ${ctx_input_fmt}/${ctx_max_fmt}"
line1="${line1} ${GRAY}|${RESET} ${BLUE_VIVID}Σ ${session_tokens_fmt}${RESET}"
line1="${line1} ${GRAY}|${RESET} ${CYAN_VIVID}${cost_fmt}${RESET}"
if [ -n "$session_duration_fmt" ]; then
  line1="${line1} ${GRAY}|${RESET} ${YELLOW_TRUE}${session_duration_fmt}${RESET}"
fi

# --- line 2: repo | -removed / +added | branch | worktree | PR-link ---
# branch and worktree always show now -- "-" is used as a placeholder when
# there's no git branch (not a repo) or no active --worktree session, so the
# segments/separators are always present instead of disappearing.
branch_display="${branch:--}"
worktree_display="${worktree_name}"
if [ -z "$worktree_display" ] || [ "$worktree_display" = "null" ]; then
  worktree_display="-"
fi

line2=""
if [ -n "$repo_name" ] && [ "$repo_name" != "null" ]; then
  line2="${MAGENTA_VIVID}${repo_name}${RESET} ${GRAY}|${RESET} "
fi
line2="${line2}${RED_VIVID}-${lines_removed}${RESET} ${GRAY}/${RESET} ${GREEN_VIVID}+${lines_added}${RESET}"
line2="${line2} ${GRAY}|${RESET} ${BLUE_VIVID}${branch_display}${RESET}"
line2="${line2} ${GRAY}|${RESET} ${YELLOW_TRUE}${worktree_display}${RESET}"

# PR link/badge -- only shown when an open PR exists for the current branch;
# colored by review state when available (approved=green, changes
# requested=red, pending=yellow, draft=gray, unknown=cyan).
if [ -n "$pr_number" ] && [ "$pr_number" != "null" ]; then
  case "$pr_review_state" in
    approved) pr_color="$GREEN_VIVID" ;;
    changes_requested) pr_color="$RED_VIVID" ;;
    pending) pr_color="$YELLOW_TRUE" ;;
    draft) pr_color="$GRAY" ;;
    *) pr_color="$CYAN_VIVID" ;;
  esac
  line2="${line2} ${GRAY}|${RESET} ${pr_color}PR #${pr_number}${RESET}"
fi

# --- line 3: [language badge] pwd (with $HOME shortened to ~) ---
display_dir="${cwd/#$HOME/~}"
if [ -n "$lang_badge" ]; then
  line3="${CYAN_VIVID}[${lang_badge}]${RESET} ${GRAY}${display_dir}${RESET}"
else
  line3="${GRAY}${display_dir}${RESET}"
fi

printf "%b\n%b\n%b\n" "$line1" "$line2" "$line3"
