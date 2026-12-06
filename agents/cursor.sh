# shellcheck shell=bash
# Variables set here are read by lib/agent.sh, and HR_FLAGS/HR_ENV come from it.
# shellcheck disable=SC2034,SC2154
# Cursor CLI (cursor-agent). Hooks: ~/.cursor/hooks.json.
# cursor-agent does not report its status to herdr, so this does both:
# the status on every event and the resume command on session start and
# on every prompt.

HR_APP=cursor-agent
HR_STATUS=1
HR_FLAG_SPEC="-f:0 --force:0 --yolo:0 --auto-review:0 --approve-mcps:0 --trust:0
--model:1 --mode:1 --plan:0 --sandbox:1 --add-dir:1 --plugin-dir:1"
HR_FLAG_SPEC=${HR_FLAG_SPEC//$'\n'/ }
HR_RESUME_EVENTS="sessionStart beforeSubmitPrompt"
HR_PROCESS='[ /](cursor-agent|agent)( |$)|/cursor-agent/'

agent_session_id() {
	jq -r '.conversation_id // .session_id // empty' 2>/dev/null
}

# Cursor keeps chats per workspace, so resume in the workspace root.
agent_cwd() {
	jq -r '.workspace_roots[0] // .cwd // empty' 2>/dev/null
}

agent_argv() {
	RESUME=(cursor-agent ${HR_FLAGS[@]+"${HR_FLAGS[@]}"} "--resume=$1")
}

# agent_interactive ARGS: the agent's own screen, not a subcommand or --print.
agent_interactive() {
	local arg
	for arg in "$@"; do
		case "${arg}" in
			-p | --print | -v | --version | -h | --help) return 1 ;;
			*) ;;
		esac
	done
	case "${1:-}" in
		persist | install-shell-integration | uninstall-shell-integration | login | logout) return 1 ;;
		mcp | plugin | worker | status | whoami | models | team | bedrock | about) return 1 ;;
		update | create-chat | generate-rule | rule | help) return 1 ;;
		*) return 0 ;;
	esac
}

# agent_status EVENT INPUT
agent_status() {
	case "$1" in
		sessionStart | sessionEnd) echo idle ;;
		beforeSubmitPrompt | postToolUse | postToolUseFailure) echo working ;;
		stop)
			case "$(hr_json '.status // "completed"' "$2")" in
				error) echo error ;;
				aborted) echo idle ;;
				*) echo "done" ;;
			esac
			;;
		*) ;;
	esac
}

# No hook runs while Cursor asks a question or waits for an approval, but its
# terminal title says so: "<chat> - ❓ Waiting for you", "<chat> - 🔐 Waiting
# for confirmation", "<chat> - ✅ Ready", and "<chat> - ⏳ Working" and the like
# while it works (the emoji can be turned off). A title without " - " is the
# chat name alone and says nothing.
HR_TITLE_WATCH=1

agent_title_status() {
	case "$1" in
		*" - "*"Waiting for you") TITLE_STATUS="blocked question" ;;
		*" - "*"Waiting for confirmation") TITLE_STATUS="blocked permission" ;;
		*" - "*Ready) TITLE_STATUS=idle ;;
		*" - "*) TITLE_STATUS=working ;;
		*) TITLE_STATUS="" ;;
	esac
}

# Cursor waits for a JSON answer; beforeSubmitPrompt must let the prompt go.
agent_reply() {
	if [[ "$1" == beforeSubmitPrompt ]]; then
		echo '{"continue":true}'
	else
		echo '{}'
	fi
}
