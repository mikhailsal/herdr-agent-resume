# herdr-agent-resume

Hooks that make coding agents come back by themselves in
[herdr](https://herdr.dev) after a reboot, a crash or a core restart.

herdr-core (`hc`) keeps terminals across restarts, and since 0.1.23 it restarts
the program in a kept terminal if the program told it how, through the OSC 7577
resume protocol. Claude Code, Cursor CLI, Antigravity CLI and Freehand do not
speak that protocol yet, and Codex does only when started without flags such as
`--yolo` ([more](#codex-0176-and-later)), so after a reboot their terminals come
back as a bare shell. These hooks tell herdr the exact resume command for the
running conversation, for example `claude --resume <session-id>`.

| Agent | Hooks file | Resume command herdr gets |
|---|---|---|
| Claude Code | `~/.claude/settings.json` | `claude [flags] --resume <id>` |
| Codex CLI | `~/.codex/hooks.json` | `codex resume --no-daemon [flags] <id>` |
| Cursor CLI | `~/.cursor/hooks.json` | `cursor-agent [flags] --resume=<id>` |
| Antigravity CLI | `~/.gemini/config/hooks.json` | `agy [flags] --conversation <id>` |
| [Freehand](https://github.com/microsoft/FreeHand) | `~/.freehand/config.json` | `freehand --resume <id>` |

herdr gets each command behind `bin/herdr-agent-run <agent>`. When herdr
resumes an agent, that wrapper reports the command again at once and then
becomes the agent. Codex and Cursor run no hook after a resume until the first
prompt, so without it a second restart before that prompt would lose them; it
also shows Cursor in herdr as idle right away. The commands herdr keeps point
into this clone, so keep the clone where it is.

The launch flags that matter are kept (`--dangerously-skip-permissions`,
`--yolo`, `--model ...` and so on); prompts and old session ids are dropped.
Freehand needs none: a session keeps its own model, effort and permissions. The
report is sent when a session starts and again on every prompt (in Freehand
after every turn), so it follows new chats and resumed sessions. A new Claude
Code session is not saved until its first prompt, so until then herdr gets
plain `claude [flags]` and brings back a new session.

A new chat inside a running agent is picked up as follows:

| Agent | New chat | Until its first prompt herdr brings back | From its first prompt |
| --- | --- | --- | --- |
| Claude Code | `/clear` | a new session (`claude [flags]`) | the new session |
| Codex | `/new` | the previous chat | the new chat |
| Cursor CLI | `/clear` | the previous chat | the new chat |
| Antigravity CLI | | the previous chat | the new chat |
| Freehand | `/new`, `/fork` | the new session | the new session |

Codex and Cursor run no hook when a new chat starts, and agy none before a
prompt, so herdr learns of the new chat from its first prompt; a chat with no
prompt yet has nothing to lose. The Antigravity row follows from its hooks
and was not tried live.

An agent that another one of its kind runs in the same terminal, such as
`codex exec` started by Codex or `claude -p` by Claude Code, reports nothing:
herdr brings back the session you see. `freehand -p` and `freehand web` never
report.

A Codex attached to a running app-server daemon reports nothing to herdr: its
hooks run in the daemon, outside the herdr terminal. Start it with
`--no-daemon` when a daemon runs.

Cursor CLI also gets its status shown in herdr (working, done, idle, error,
and blocked while it asks a question or waits for an approval): unlike Claude
Code, Codex and agy, it does not report it on its own. Neither does Freehand,
for which these hooks only add the resume command. When Cursor continues a
chat (`--resume`, `ls`, `resume`) it runs no hook until the first prompt, and
herdr cannot tell it is an agent from its process name. So the installer adds
`cursor-agent` and `agent` functions for herdr terminals that start it through
`bin/herdr-agent-run --start`, which shows it as idle at once.

## Install

Runs on Linux and macOS (see [macOS](#macos)). Needs bash 3.2 or later (the
one a Mac comes with will do), jq and herdr-core 0.1.23 or later.

```sh
git clone https://github.com/mikhailsal/herdr-agent-resume
cd herdr-agent-resume
./install.sh            # or: make install
```

The installer only touches the agents that are installed, adds each hook once
(running it again changes nothing), and backs up every file it changes as
`<file>.bak-herdr-agent-resume-<time>`. Restart running agents afterwards (a
running Freehand picks the hooks up by itself). The shell functions it adds to
`~/.bashrc`, and to `~/.zshrc` if you use zsh (for Codex, Cursor and agy, only
inside herdr terminals), take effect in new terminals, or after `exec bash`
(`exec zsh`).

Codex asks once to trust new hooks: choose "Trust all and continue".
Codex runs its hooks only once a session has a prompt, so a fresh or resumed
Codex reports at its first prompt.

Remove everything it added with `./install.sh --uninstall`.

## Codex and its shared background server

Codex can run sessions in a shared background server (`codex app-server`
daemon) and show them in the terminal. Hooks then run in that server, outside
the herdr terminal, and cannot tell herdr anything. The installer adds a small
`codex` function to `~/.bashrc` that, only inside herdr terminals, starts Codex
with `--no-daemon`, the way the herdr app starts it, and the resume command
keeps that flag. A conversation that is still open in the shared server has to
be closed there first: Codex shows "This conversation is open in another app"
and takes it over when you press `r`.

## Codex 0.176 and later

Codex now speaks the resume protocol itself, but says nothing when it is started
with `--yolo`, `--sandbox`, `--add-dir`, `-c` and other flags that its plain
`codex resume <id>` would lose. It also hides herdr's token
(`OSC7577_TOKEN`) from its hooks, and a report without the token does not count.
The hook then reads the token from the terminal's shell, which herdr started
with it, so Codex comes back with its flags as before. That needs `/proc`: on
macOS only what Codex reports itself is left.

## Antigravity and the locked keyring

agy keeps its login in the desktop keyring, which stays locked when nobody has
logged in to the desktop, for example after a reboot of a machine you use
remotely. When agy sees an SSH session it keeps its login in a file instead.
The installer adds a small `agy` function to `~/.bashrc` that, only inside herdr
terminals, starts agy with `SSH_CONNECTION` set, and the resume command keeps
that variable. Sign in once in that mode (agy prints a URL and asks for a code).

## Tested

On Linux with herdr-core 0.1.23, Claude Code 2.1.337, Codex 0.174.0, Cursor
CLI 2026.12.04 and Antigravity CLI 1.5.25:

- **A real reboot.** Seven agents in herdr terminals (four Claude Code, two
  Codex, one Cursor) were running when the machine rebooted. Once the herdr
  app reconnected and started herdr-core, all seven came back by themselves
  within five seconds, each in its own folder and conversation, and showed
  as idle in herdr. Each reported its resume command again right away, so the
  next reboot needs nothing either.
- **Crashes.** In a separate herdr-core, killed the way herdr-core's own tests
  do it, Claude Code, Codex and Cursor came back twice in a row with no prompt
  in between, and Antigravity came back once.
- **Codex 0.177.3** with `--yolo`, in a separate herdr-core killed the same way:
  came back twice in a row with no prompt in between, and a `codex exec` it ran
  did not take its place.
- **Freehand 0.1.3**, in a separate herdr-core killed the same way: came back
  with its conversation and model three times in a row with no prompt in
  between, and also before its first prompt. It followed `/new` and
  `/fork`, and a `freehand -p` run inside it did not take its place.

## macOS

The hooks are written to work on a Mac as it comes: on its bash 3.2, with
`ps` where Linux has `/proc`, with `shasum` where there is no `sha256sum`, and
with the shell functions in `~/.zshrc`. CI runs the whole test suite on macOS
with the system bash and tools, including a test on a real process tree.

But nobody has tried them with herdr on a real Mac yet. If you do, please open
an issue and say how it went, whether it worked or not. Pull requests are very
welcome.

Two differences are known, both because macOS has no `/proc`:

- The hooks read the agent's launch flags from `ps`, which joins the arguments
  with spaces. A flag value that contains a space is kept as separate words.
- Codex 0.176 and later started with `--yolo` or similar flags is not brought
  back (see [above](#codex-0176-and-later)).

## Known limits

- If herdr-core stops and starts again within a few seconds, for example when
  the herdr app starts it right after `hc server stop`, an agent that is still
  shutting down at that moment comes back as a plain shell
  ([herdr-core#550](https://github.com/herdrdev/herdr-core/issues/550)).
  A reboot is not affected: by then every agent has exited.
- An agent that is lost again within 10 seconds of being brought back comes back
  as a plain shell the next time: herdr-core's guard against restart loops.
- Cursor CLI runs no hook while it asks a question or waits for an approval
  ([a known Cursor bug](https://forum.cursor.com/t/cursor-cli-askquestion-tool-skips-pretooluse-and-posttooluse-hooks/161836)),
  so the blocked status comes from its terminal title instead (see
  [How it works](#how-it-works)). If Cursor stops putting its state in the
  title, or the title is turned off, herdr shows such a wait as working.
- Claude Code reports its status to herdr itself, and only if herdr answers
  its question at startup within a few seconds. On a heavily loaded machine
  the answer can come too late; that Claude then shows as `bash` in herdr's
  list for the whole session, though it still comes back after a reboot.
  Start it again with `claude --resume <session id>`
  ([investigation](docs/investigations/2026-12-25-claude-missing-from-herdr-list.md)).

## How it works

Each hook runs `bin/herdr-agent-hook <agent> <event>` with the hook's JSON on
stdin. Inside a herdr terminal (`HC_TERMINAL_ID` is set) it finds the agent
process, builds the resume command and writes a signed OSC 7577 report to the
agent's terminal; herdr-core keeps it and runs it when it restores the
terminal. Outside herdr it does nothing but print the reply the agent expects.
It never blocks a prompt or a tool call, and always exits 0.

When herdr restores the terminal it runs `bin/herdr-agent-run`, which reports
the same command for its own process and then execs the agent, so the process
id in the report stays right.

Cursor shows its state in the terminal title (`<chat> - ❓ Waiting for you`,
`<chat> - 🔐 Waiting for confirmation`, `<chat> - ⏳ Working`), but runs no hook
when it starts waiting. So its first hook in a session (a session start or a
prompt) also starts `bin/herdr-agent-watch` in the background, one per Cursor
process. It follows the title with `hc events` and reports blocked while Cursor
waits, then working or idle when the wait ends; everything else stays with the
hooks. It exits when Cursor does.

Set `HR_DEBUG_LOG=/tmp/herdr-agent-hook.log` in the agent's environment to log
what the hook reports.

## Development

```sh
make hooks   # run the checks before every push
make check   # shellcheck, shfmt, size limits, bats tests
```

See [CLAUDE.md](CLAUDE.md) for the limits.

## License

MIT
