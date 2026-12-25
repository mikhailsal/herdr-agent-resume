# shellcheck shell=bash
# Variables set here are read by lib/agent.sh.
# shellcheck disable=SC2034
# Freehand (freehand). Hooks: ~/.freehand/config.json.
# It runs on_session_start whenever a session opens (at start, /new, /resume
# and /fork), so herdr always has the one on screen; post_turn repeats the
# report. A session keeps its own model, effort and permissions, also when they
# are changed inside it, so no launch flag is kept: --model would undo a /model.

HR_APP=freehand
HR_FLAG_SPEC=""
HR_RESUME_EVENTS="on_session_start post_turn"
# A Python script: "<venv>/bin/python <path>/freehand".
HR_PROCESS='[ /]freehand( |$)'

# Whether the Freehand that ran this hook shows its session in the terminal.
# "freehand -p" (also one that the Freehand on screen runs) and "freehand web"
# do not, and run the same hooks.
freehand_on_screen() {
	local runner arg
	runner=$(hr_runner_pid) || return 1
	while IFS= read -r -d '' arg || [[ -n "${arg}" ]]; do
		case "${arg}" in
			-p* | --print* | web) return 1 ;;
			*) ;;
		esac
	done < <(hr_cmdline_of "${runner}")
	return 0
}

agent_session_id() {
	if ! freehand_on_screen; then
		hr_log "skip freehand: -p or web"
		return 0
	fi
	jq -r '.session // empty' 2>/dev/null
}

agent_cwd() {
	jq -r '.cwd // empty' 2>/dev/null
}

agent_argv() {
	RESUME=(freehand --resume "$1")
}

agent_status() {
	:
}

agent_reply() {
	:
}
