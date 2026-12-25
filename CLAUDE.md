# herdr-agent-resume

Agent hooks that report a resume command (OSC 7577) and, for Cursor CLI, a
status (OSC 7501) to herdr-core. Bash only; jq is the one dependency.

## Layout

- `bin/herdr-agent-hook` - entry point every hook calls: `<agent> <event>`, JSON on stdin
- `bin/herdr-agent-run` - what herdr runs to resume an agent: reports again, then execs it
- `bin/herdr-agent-watch` - started by Cursor's hooks: follows its terminal title
  and reports the waits no hook sees (logic in `lib/watch.sh`)
- `lib/agent.sh` - the flow shared by all agents
- `lib/herdr.sh` - OSC 7501/7577 reports (wire format: herdr-core `crates/herdr-core/src/resume/protocol.rs`)
- `lib/proc.sh` - finding the agent process, its terminal and launch flags
- `lib/watch.sh` - the title watcher: one per agent process, via `hc events`
- `agents/<name>.sh` - per agent: session id, resume command, kept flags, reply
- `install.sh` - wires the hooks into each agent's config, `--uninstall` removes them
- `tests/*.bats` - bats tests; `protocol.bats` checks herdr-core's published vectors;
  `proc.bats` finds an agent in a real process tree and in macOS `ps` output;
  `watch.bats` runs the title watcher against a fake `hc events` stream;
  `tests/helpers.bash` decodes what a test wrote to its fake terminal
- `docs/investigations/` - write-ups of past incidents: symptom, cause, how it
  was reproduced and how to check it next time

## Rules

- A hook must never break the agent: always exit 0, never print anything
  Claude or Codex would take as context, and give Cursor the JSON it expects.
- Hooks run before every prompt, so keep them fast: no process in a loop, and
  read `/proc` rather than run `ps` (one `ps` takes 70 ms or more on a busy
  machine; `lib/proc.sh` falls back to it only without `/proc`).
- `bin/herdr-agent-run` must always exec the agent, whatever its report does.
- Keep `install.sh` idempotent and reversible; back up files before changing them.
- Linux and macOS both: write for bash 3.2 (no `mapfile`, no `declare -A`, an
  array that may be empty is expanded as `${a[@]+"${a[@]}"}` under `set -u`)
  and for BSD tools (no `/proc` without a `ps` fallback, no `readlink -f`,
  `base64 -w`, `sed -i` or `sha256sum` without a fallback).

## Quality gates

Run `make check` (`scripts/check.sh`); CI runs the same on every push and pull
request, and `make hooks` installs it as a pre-push hook.

- shellcheck with `--enable=all` at style severity (exceptions in `.shellcheckrc`)
- shfmt (settings in `.editorconfig`)
- size limits (`scripts/check-sizes.sh`): source files at most 500 lines, test
  files at most 1000, functions at most 80. Exceptions go in
  `scripts/size-allowlist.txt` with their current size; they may shrink, never
  grow. Split by responsibility before a limit is reached; do not raise a limit
  or add an exception without the owner's agreement.
- bats tests (`bats tests`); CI also runs them on macOS with the system bash
  3.2 and BSD tools
