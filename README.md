# claude-statusline

A two-row status line for [Claude Code](https://claude.com/claude-code): how much budget is left, and where you are. One bash script, about 11 ms per update.

![Two examples: a normal session, and one where context, quota and cache all need attention](screenshot.png)

**Row 1, budget**

| Part | Meaning |
|---|---|
| `ctx ████▋ 46% 184k` | Context window used, in percent and tokens. Yellow from 60%, red from 80%. |
| `5h 38%` | 5-hour quota used. Yellow from 50%, red from 80%. |
| `⇣17` / `⇡22` | Pace: 17 points less, or 22 points more, of the quota used than of the time passed. |
| `2h13m` | Time until the 5-hour quota resets. |
| `7d 81%` | Weekly quota. Appears from 50%, when you are more than 10 points ahead of pace, or when there is no 5-hour number. |
| `cache cold in 6m` | The prompt cache is about to expire, so the next message will cost more. Appears only when it matters. |

**Row 2, location:** folder, git branch, changed files (`●3`), lines added and removed, worktree, model and effort. If you use the ponytail plugin, its mode shows too.

In a narrow terminal the least important parts drop out first.

## Install

Needs Linux, bash 5, `jq`, `git` and a [Nerd Font](https://www.nerdfonts.com) for the branch icon.

```bash
git clone https://github.com/as1furrahman/claude-statusline
cp claude-statusline/statusline.sh ~/.claude/
```

Then add this to `~/.claude/settings.json`:

```json
"statusLine": {
  "type": "command",
  "command": "~/.claude/statusline.sh",
  "refreshInterval": 30
}
```

`refreshInterval` keeps the countdowns moving while Claude Code is idle. To uninstall, delete that entry and the script.

## Plans

| Plan | Quota shown |
|---|---|
| Pro, Max, Ultra | 5-hour and weekly |
| Company account behind a Claude apps gateway | `spend 63%` |
| API key | None, because Claude Code doesn't send any |

Quota numbers appear after the first reply in a session.

## Good to know

- Colors come from your terminal's own 16-color palette, so the bar follows your theme.
- Git runs in the background with a time limit, so a slow repo doesn't freeze the bar.
- Weekly limits for a single model aren't shown, because Claude Code doesn't pass them to status lines. Use `/usage` for those.
- Double-width characters (such as Chinese or Japanese) in folder or branch names count as one column, so a row can run a little long.
- macOS isn't supported: it ships bash 3.2 and has no `timeout` or `flock`.

## Tests

```bash
bash statusline.test.sh
```

A few checks measure speed, so they can fail on a slow or busy machine.

## License

[MIT](LICENSE)
