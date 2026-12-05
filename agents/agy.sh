# shellcheck shell=bash
# Variables set here are read by lib/agent.sh, and HR_FLAGS/HR_ENV come from it.
# shellcheck disable=SC2034,SC2154
# Antigravity CLI (agy). Hooks: ~/.gemini/config/hooks.json.
# agy reports its own status to herdr; this only adds the resume command.
# agy stores its login in a file instead of the desktop keyring when it sees an
# SSH session, so SSH_* variables it was started with are kept on resume.

HR_APP=agy
HR_FLAG_SPEC="--dangerously-skip-permissions:0 --mode:1 --model:1 --effort:1
--agent:1 --project:1 --sandbox:0 --add-dir:1 --settings:1"
HR_FLAG_SPEC=${HR_FLAG_SPEC//$'\n'/ }
HR_RESUME_EVENTS="SessionStart PreInvocation"
HR_PROCESS='[ /]agy( |$)'

agent_session_id() {
	jq -r 'select((.invocationNum // 0) == 0) | .conversationId // empty' 2>/dev/null
}

agent_cwd() {
	jq -r '(.cwd | select(. != "")) // .workspacePaths[0] // empty' 2>/dev/null
}

agent_argv() {
	if [[ ${#HR_ENV[@]} -gt 0 ]]; then
		RESUME=(env "${HR_ENV[@]}" agy ${HR_FLAGS[@]+"${HR_FLAGS[@]}"} --conversation "$1")
	else
		RESUME=(agy ${HR_FLAGS[@]+"${HR_FLAGS[@]}"} --conversation "$1")
	fi
}

agent_status() {
	:
}

agent_reply() {
	echo '{}'
}
