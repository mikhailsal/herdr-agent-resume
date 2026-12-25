# Claude Code missing from herdr's agent list (2026-12-25)

## Summary

A running Claude Code session did not appear in herdr's agent list. `hc ls`
showed its terminal as `bash` with no status. The resume record was in place,
so herdr would still have brought the session back after a reboot.

The cause is in Claude Code, not in this project. At startup, Claude asks the
terminal once whether it takes status reports (the OSC 7501 query). If no
answer comes in about 3 to 4.5 seconds, Claude turns status reports off for the
whole session and never asks again. On a heavily loaded machine (load average
11 to 19 on 8 cores) the answer most likely came too late. That could not be
proved for the moment the session started, because no log covered it.

Fix for an affected session: exit Claude and start it again in the same
terminal with `claude --resume <session id>`. The conversation is kept, and
Claude asks the terminal again.

Versions: Claude Code 2.1.358, herdr-core (`hc`) 0.1.23, Linux.

## How herdr knows what a terminal runs

- The agent column and the status in `hc ls` come from the program's own OSC
  7501 reports (`crates/herdr-core/src/status.rs`). herdr-core does not look at
  the process name. A terminal whose program never reported shows its argv
  (`bash`) and `status: null`.
- herdr-core clears the status when the shell is the terminal's foreground
  again (`watch_foreground` in `crates/herdr-core/src/foreground.rs`). A new
  program in that terminal has to report again.
- Claude Code reports 7501 itself, most likely through its built-in
  `cc-plugin-terminal-progress`. This project reports only OSC 7577 (the resume
  command) for Claude, and no status.
- Claude reports only if the terminal answered its startup query `OSC 7501 ; ?`.
  herdr-core's screen answers that query itself (`crates/ghostty-vt`); the
  query never reaches a viewer.

## What was found

- `hc get <t>` for the affected terminal: the foreground was `claude`,
  `status` was `null`, and `status_ms` was six days old, from when an earlier
  program in that terminal had ended. The current Claude had never reported.
- `.resume.words` in `~/.local/state/herdr-core/default/terminals.json` held a
  fresh record from our hook, so resume worked.
- Ten other Claude terminals, three of them on the same 2.1.358 binary, had a
  status. Their environment (`HC_*`, `OSC7577_TOKEN`, `TERM*`) and process tree
  matched the affected one, and the project had no settings of its own.
- Claude writes nothing to `~/.claude/debug` unless debug logging is on, so
  there was no record of what its startup query got.

## Reproduction

The test ran in a separate herdr-core in a scratch folder (`HC_SESSION`,
`XDG_RUNTIME_DIR`, `XDG_STATE_HOME`, `XDG_CONFIG_HOME` and `XDG_DATA_HOME`
pointing into it), with the user's real Claude setup and our hooks. Claude
was started as `claude --debug-file <log>`. Its log has one line that settles
the question:

```
Terminal capabilities: ... programStatus=yes (probe: OSC 7501 reply) ...
```

Results:

| Run | `programStatus` | status in herdr |
|---|---|---|
| no viewer attached | yes | `idle` |
| a viewer attached that answers nothing | yes | `idle` |
| an extra SessionStart hook `sleep 6` (via `--settings`) | yes | `idle` |
| core and holder stopped (`kill -STOP`) from 0.3 s after start for 1.5 s | yes | `idle` |
| same, for 3 s | yes | `idle` |
| same, for 4.5 s | `no (not asked yet, no answer)` | `null` |
| same, for 6 s | `no (not asked yet, no answer)` | `null` |

In the failed runs every terminal capability fell back to a guess from the
environment (`no answer`), and Claude did not report a status later either: it
was still `null` 30 seconds after the core was resumed. That is exactly what the
affected terminal looked like.

To delay the answer, stop the holder (`herdr-core hold`) together with the core.
`hc send` returned only seconds after the typed command had started, so stop
the processes from a separate poll that waits for the new `claude` process;
otherwise the query has already been answered by the time they stop.

## Ruled out

- Our SessionStart hook. In the debug logs Claude's query was answered shortly
  after our hook finished, which looked like a dependency. With a 6-second hook
  the answer still came in time, so the hook does not hold the query back.
- An attached viewer that answers nothing.
- The Claude version, the environment, and project settings (see above).

## How to check next time

```sh
hc ls --table                        # the terminal shows bash, no status
hc get <t> | jq '{status, status_ms, foreground}'
```

If the foreground is `claude` and `status` stays `null` through a turn, start
Claude once with `claude --debug-file /tmp/claude-debug.txt` and look at
`programStatus=` in the `Terminal capabilities` line.

## Open

- What delayed the answer at that start is unknown; the machine was heavily
  loaded. Claude itself may also have been too slow to read the answer in time.
- It can happen to any new Claude session on a loaded machine. Two ways to make
  it rarer, neither done: ask Claude Code to repeat the query or wait longer,
  or have this project report a status for Claude when Claude does not. The
  second needs a reliable way to tell that Claude stayed silent, or the two
  reports would fight.
- A side observation: in one debug log our `herdr-agent-hook claude
  SessionStart` took 1150 ms under that load.
  It runs alongside Claude's startup and did not cause this, but it is slower
  than a hook should be.
