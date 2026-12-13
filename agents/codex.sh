# shellcheck shell=bash
# Variables set here are read by lib/agent.sh, and HR_FLAGS/HR_ENV come from it.
# shellcheck disable=SC2034,SC2154
# Codex CLI. Hooks: SessionStart, UserPromptSubmit (~/.codex/hooks.json).
# Codex reports its own status to herdr; this only adds the resume command.
# Codex does not run SessionStart on resume, so every prompt reports too.
# Hooks run in the process that runs the session. A Codex attached to the shared
# background server (the app-server daemon) runs them there, outside herdr, so
# only a Codex started with --no-daemon reports; its resume keeps --no-daemon.
# From 0.176 on Codex reports its resume command itself, but not when started
# with --yolo, --sandbox, -c or other flags that a plain resume would lose. It
# also hides herdr's token from its hooks; see hr_token in lib/herdr.sh.

HR_APP=codex
HR_FLAG_SPEC="--yolo:0 --dangerously-bypass-approvals-and-sandbox:0 --full-auto:0
--search:0 --approve-for-me:0 -m:1 --model:1 -s:1 --sandbox:1 -a:1
--ask-for-approval:1 -p:1 --profile:1 -c:1 --config:1 --enable:1 --disable:1
--add-dir:1 --oss:0 --local-provider:1 --no-alt-screen:0"
HR_FLAG_SPEC=${HR_FLAG_SPEC//$'\n'/ }
HR_RESUME_EVENTS="SessionStart UserPromptSubmit"
HR_PROCESS='[ /]codex(\.js)?( |$)'
HR_PROGRAM='(^|/)codex$'

agent_session_id() {
	jq -r '.session_id // empty' 2>/dev/null
}

agent_cwd() {
	jq -r '.cwd // empty' 2>/dev/null
}

agent_argv() {
	RESUME=(codex resume --no-daemon ${HR_FLAGS[@]+"${HR_FLAGS[@]}"} "$1")
}

agent_status() {
	:
}

agent_reply() {
	:
}
