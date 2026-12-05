# herdr-agent-resume

Agent hooks that report a resume command (OSC 7577) and, for Cursor CLI, a
status (OSC 7501) to herdr-core. Bash only; jq is the one dependency.

## Layout

- `bin/herdr-agent-hook` - entry point every hook calls: `<agent> <event>`, JSON on stdin
- `bin/herdr-agent-run` - what herdr runs to resume an agent: reports again, then execs it
- `lib/agent.sh` - the flow shared by all agents
- `lib/herdr.sh` - OSC 7501/7577 reports (wire format: herdr-core `crates/herdr-core/src/resume/protocol.rs`)
- `lib/proc.sh` - finding the agent process, its terminal and launch flags
- `agents/<name>.sh` - per agent: session id, resume command, kept flags, reply
- `install.sh` - wires the hooks into each agent's config, `--uninstall` removes them
- `tests/*.bats` - bats tests; `protocol.bats` checks herdr-core's published vectors;
  `tests/helpers.bash` decodes what a test wrote to its fake terminal

## Rules

- A hook must never break the agent: always exit 0, never print anything
  Claude or Codex would take as context, and give Cursor the JSON it expects.
- `bin/herdr-agent-run` must always exec the agent, whatever its report does.
- Keep `install.sh` idempotent and reversible; back up files before changing them.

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
- bats tests (`bats tests`)
