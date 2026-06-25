# claude-statusline

A dense, single-line, zero-dependency status line for [Claude Code](https://code.claude.com).

Everything you want to glance at — model, reasoning effort, directory, git state, context-window fill, rate-limit usage with reset countdown, and session cost — packed into one line at the bottom of the TUI.

```
Opus·1M   ⚡high   ~/projects/app  master ±2   ⌗ 34% ▓▓▓░░░░░░░   5h 23% · 7d 41% ↺2h14m   $1.20
```

Colours ramp green → amber → red as things fill up, so the line tells you when you're running low on context or hitting a rate limit without you having to read the numbers.

---

## What each segment means

| Segment | Example | Meaning |
|---|---|---|
| **Model · context size** | `Opus·1M` | Active model and its context-window size (`1M` / `200K`). |
| **Reasoning effort** | `⚡high` | Current effort level (`low`→`max`), colour-ramped by cost/latency. Hidden on models without the effort parameter. |
| **Directory** | `~/projects/app` | Working directory, home-abbreviated and capped to the last 3 path segments. |
| **Git** | `master ±2` | Branch + count of dirty files (`±N`). Prefixed `⑂` inside a worktree. |
| **Context window** | `⌗ 34% ▓▓▓░░░░░░░` | How full the context window is, with a 10-cell bar. Goes red and blinks past 90%. |
| **Usage** | `5h 23% · 7d 41% ↺2h14m` | Pro/Max rate-limit usage (5-hour and 7-day) plus a countdown to the next reset. |
| **Cost** | `$1.20` | Total cost of the current session. |

Anything not available right now — rate limits before the first API response, effort on a model that doesn't support it, git info outside a repo — is simply omitted. No `null`, no errors, no noise.

---

## Requirements

- **Claude Code** (any recent version with [status line support](https://code.claude.com/docs/en/statusline))
- **`jq`** — `brew install jq` (macOS) / `apt install jq` (Debian/Ubuntu)
- **`git`** — for the branch/dirty segment (optional; the line still renders without it)

Works on macOS and Linux. The git lookup is cached per session and refreshed every 5 seconds, so it stays snappy even in large repositories.

---

## Install

### One command

```bash
git clone https://github.com/danielnatoli/claude-statusline.git
cd claude-statusline
./install.sh
```

The installer copies the script to `~/.claude/statusline.sh`, makes it executable, and wires it into `~/.claude/settings.json` (backing up the existing file first). Restart Claude Code and you're done.

### Manual

1. Copy `statusline.sh` somewhere stable and make it executable:
   ```bash
   mkdir -p ~/.claude
   cp statusline.sh ~/.claude/statusline.sh
   chmod +x ~/.claude/statusline.sh
   ```
2. Add this to `~/.claude/settings.json`:
   ```json
   {
     "statusLine": {
       "type": "command",
       "command": "/ABSOLUTE/PATH/TO/.claude/statusline.sh"
     }
   }
   ```
   Use an absolute path (`~` is not expanded here). On most machines that's `/Users/<you>/.claude/statusline.sh` (macOS) or `/home/<you>/.claude/statusline.sh` (Linux).
3. Restart Claude Code.

---

## Customise

The script is a single, commented Bash file — open it and tweak.

- **Colours** live in the `--- colours ---` block near the top (ANSI 256-colour codes). Change `C_MODEL`, `C_DIR`, etc.
- **Percentage thresholds** (when context/usage turn amber/red) are in `pct_colour()`.
- **Bar width** — the `bar "$ctxpct" 10` call sets cells; change `10`.
- **Drop a segment** — comment out its `segs+=(...)` line in the `=== assemble ===` block.

---

## How it works

Claude Code pipes a JSON payload to the status-line command on every refresh (debounced ~300ms). The script reads that payload from stdin and pulls:

- `model.display_name`, `context_window.*` — model and context fill
- `effort.level` — reasoning effort (reflects live mid-session changes)
- `rate_limits.{five_hour,seven_day}` — Pro/Max usage (populated after the first API response)
- `cost.total_cost_usd`, `workspace.current_dir`, `session_id`

Git branch and dirty state aren't in the payload, so they're read directly from `git` and cached to `$TMPDIR` keyed on the session id.

See the [official status line docs](https://code.claude.com/docs/en/statusline) for the full payload schema.

---

## License

MIT — see [LICENSE](LICENSE).
