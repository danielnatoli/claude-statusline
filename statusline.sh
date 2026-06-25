#!/usr/bin/env bash
# Claude Code status line — dense, single-line, zero-dependency
# ---------------------------------------------------------------------------
# Renders a single dense line at the bottom of the Claude Code TUI:
#
#   Opus·1M   ⚡high   ~/projects/app  master ±2   ⌗ 34% ▓▓▓░░░░░░░   5h 23% · 7d 41% ↺2h14m   $1.20
#
# Segments (left → right):
#   model·context-size · reasoning-effort · directory · git branch+dirty
#   · context-window %+bar · 5h/7d usage % + reset countdown · session cost
#
# Data source: the JSON payload Claude Code pipes to this command on stdin.
#   /context  → context_window.used_percentage   (pre-calculated, native)
#   /effort   → effort.level (low/medium/high/xhigh/max; reflects live mid-
#               session changes; absent on models without the effort param —
#               ultrathink reports as xhigh, not a distinct level)
#   /usage    → rate_limits.{five_hour,seven_day} (Pro/Max only, after 1st API
#               response in the session — blank until then, by design)
# Docs: https://code.claude.com/docs/en/statusline
#
# Design notes:
#   - Zero external deps beyond jq + git (both standard on most dev machines).
#   - Git branch/dirty is NOT in the payload, so it's read from git and cached
#     to $TMPDIR keyed on session_id, refreshed every 5s (the command re-runs on
#     a 300ms debounce — uncached `git status` would be felt in big repos).
#   - Graceful blanks: any field that's absent (early session, non-subscriber,
#     post-/compact) is simply omitted rather than printing null/errors.
# ---------------------------------------------------------------------------
set -o pipefail

input=$(cat)

# --- jq fallback -----------------------------------------------------------
if ! command -v jq >/dev/null 2>&1; then
  printf 'statusline: jq not found (brew install jq)\n'
  exit 0
fi

# Extract a field, mapping null/absent -> empty string.
j() { printf '%s' "$input" | jq -r "${1} // empty" 2>/dev/null; }

# --- colours (ANSI 256) ----------------------------------------------------
ESC=$'\033'
R="${ESC}[0m"
DIM="${ESC}[2m"
C_MODEL="${ESC}[38;5;75m"    # blue
C_DIR="${ESC}[38;5;109m"     # muted cyan
C_GIT="${ESC}[38;5;143m"     # khaki
C_COST="${ESC}[38;5;244m"    # grey (de-emphasised)
C_MUTE="${ESC}[38;5;244m"    # grey punctuation
SEP="  ${ESC}[38;5;240m│${R}  "

# Colour for a percentage: green <50, amber 50-79, red 80-89, blinking red >=90.
pct_colour() {
  local p="${1%.*}"; p="${p:-0}"
  if   [ "$p" -ge 90 ] 2>/dev/null; then printf '%s' "${ESC}[38;5;196;5m"
  elif [ "$p" -ge 80 ] 2>/dev/null; then printf '%s' "${ESC}[38;5;196m"
  elif [ "$p" -ge 50 ] 2>/dev/null; then printf '%s' "${ESC}[38;5;214m"
  else                                    printf '%s' "${ESC}[38;5;78m"
  fi
}

# Colour for reasoning effort: ramps green (low) → red (max) so the cost/latency
# implication of the current level reads at a glance.
effort_colour() {
  case "$1" in
    low)    printf '%s' "${ESC}[38;5;78m"  ;;  # green
    medium) printf '%s' "${ESC}[38;5;75m"  ;;  # blue
    high)   printf '%s' "${ESC}[38;5;214m" ;;  # amber
    xhigh)  printf '%s' "${ESC}[38;5;208m" ;;  # orange
    max)    printf '%s' "${ESC}[38;5;196m" ;;  # red
    *)      printf '%s' "${DIM}"           ;;
  esac
}

# A 10-cell progress bar for a percentage.
bar() {
  local p="${1%.*}"; p="${p:-0}"; local w="${2:-10}"
  [ "$p" -lt 0 ] 2>/dev/null && p=0
  [ "$p" -gt 100 ] 2>/dev/null && p=100
  local filled=$(( p * w / 100 ))
  local empty=$(( w - filled ))
  local out="" i
  for ((i=0; i<filled; i++)); do out="${out}▓"; done
  for ((i=0; i<empty;  i++)); do out="${out}░"; done
  printf '%s' "$out"
}

# Format an "until reset" countdown from a Unix epoch.
fmt_eta() {
  local target="$1" now diff h m
  now=$(date +%s)
  diff=$(( target - now ))
  [ "$diff" -lt 0 ] && diff=0
  h=$(( diff / 3600 )); m=$(( (diff % 3600) / 60 ))
  if [ "$h" -gt 0 ]; then printf '%dh%02dm' "$h" "$m"; else printf '%dm' "$m"; fi
}

# === gather =================================================================

# Model + context-window size tag (1M / 200K).
model=$(j '.model.display_name'); model="${model:-Claude}"
ctxsize=$(j '.context_window.context_window_size')
case "$ctxsize" in
  1000000) ctag="1M" ;;
  200000)  ctag="200K" ;;
  ""|null) ctag="" ;;
  *)       ctag="$(( ctxsize / 1000 ))K" ;;
esac

# Reasoning effort (low/medium/high/xhigh/max; absent on models without the param).
effort=$(j '.effort.level')

# Directory: home-abbreviated, capped at last 3 path components.
cwd=$(j '.workspace.current_dir'); [ -z "$cwd" ] && cwd=$(j '.cwd')
dir="${cwd/#$HOME/~}"
if [ -n "$dir" ]; then
  IFS='/' read -ra _p <<< "$dir"
  n=${#_p[@]}
  if [ "$n" -gt 3 ]; then
    dir="…/${_p[n-3]}/${_p[n-2]}/${_p[n-1]}"
  fi
fi

# Git branch + dirty count, cached per session for 5s.
sid=$(j '.session_id'); sid="${sid:-default}"
sid_safe=$(printf '%s' "$sid" | tr -c 'A-Za-z0-9_-' '_')
cache="${TMPDIR:-/tmp}/cc-statusline-git-${sid_safe}"
git_info=""
wt=$(j '.workspace.git_worktree')
if [ -n "$cwd" ] && git -C "$cwd" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  mtime=$(stat -f %m "$cache" 2>/dev/null || stat -c %Y "$cache" 2>/dev/null || echo 0)
  age=$(( $(date +%s) - mtime ))
  if [ -f "$cache" ] && [ "$age" -lt 5 ]; then
    git_info=$(cat "$cache")
  else
    branch=$(git -C "$cwd" symbolic-ref --short HEAD 2>/dev/null \
             || git -C "$cwd" rev-parse --short HEAD 2>/dev/null)
    dirty=$(git -C "$cwd" status --porcelain 2>/dev/null | grep -c '^' )
    if [ -n "$branch" ]; then
      if [ "$dirty" -gt 0 ] 2>/dev/null; then
        git_info="${branch} ±${dirty}"
      else
        git_info="${branch}"
      fi
    fi
    printf '%s' "$git_info" > "$cache" 2>/dev/null
  fi
fi
[ -n "$wt" ] && [ -n "$git_info" ] && git_info="⑂ ${git_info}"

# Context window %.
ctxpct=$(j '.context_window.used_percentage'); ctxpct="${ctxpct%.*}"

# Rate limits (Pro/Max, after first API response).
h5=$(j '.rate_limits.five_hour.used_percentage')
d7=$(j '.rate_limits.seven_day.used_percentage')
reset5=$(j '.rate_limits.five_hour.resets_at')

# Session cost.
cost=$(j '.cost.total_cost_usd')
costfmt=$(printf '%.2f' "${cost:-0}" 2>/dev/null || printf '0.00')

# === assemble ===============================================================
segs=()

# model
segs+=("${C_MODEL}${model}${ctag:+·${ctag}}${R}")

# reasoning effort
[ -n "$effort" ] && segs+=("$(effort_colour "$effort")⚡${effort}${R}")

# directory
[ -n "$dir" ] && segs+=("${C_DIR}${dir}${R}")

# git
[ -n "$git_info" ] && segs+=("${C_GIT}${git_info}${R}")

# context window
if [ -n "$ctxpct" ]; then
  col=$(pct_colour "$ctxpct")
  segs+=("${col}⌗ ${ctxpct}% $(bar "$ctxpct" 10)${R}")
else
  segs+=("${DIM}⌗ —${R}")
fi

# usage (5h / 7d + reset)
if [ -n "$h5$d7" ]; then
  u=""
  [ -n "$h5" ] && u="$(pct_colour "$h5")5h ${h5%.*}%${R}"
  if [ -n "$d7" ]; then
    [ -n "$u" ] && u="${u} ${C_MUTE}·${R} "
    u="${u}$(pct_colour "$d7")7d ${d7%.*}%${R}"
  fi
  if [ -n "$reset5" ]; then
    u="${u} ${C_MUTE}↺$(fmt_eta "$reset5")${R}"
  fi
  segs+=("$u")
fi

# cost
segs+=("${C_COST}\$${costfmt}${R}")

# join with separators
out=""
for i in "${!segs[@]}"; do
  [ "$i" -gt 0 ] && out="${out}${SEP}"
  out="${out}${segs[i]}"
done

printf '%s\n' "$out"
