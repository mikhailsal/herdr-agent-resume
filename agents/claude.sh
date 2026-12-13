# shellcheck shell=bash
# Variables set here are read by lib/agent.sh, and HR_FLAGS/HR_ENV come from it.
# shellcheck disable=SC2034,SC2154
# Claude Code. Hooks: SessionStart, UserPromptSubmit (~/.claude/settings.json).
# Claude reports its own status to herdr; this only adds the resume command.

HR_APP=claude-code
HR_FLAG_SPEC="--dangerously-skip-permissions:0 --allow-dangerously-skip-permissions:0
--permission-mode:1 --model:1 --effort:1 --fallback-model:1 --agent:1 --add-dir:1
--chrome:0 --no-chrome:0 --ide:0 --settings:1 --mcp-config:1 --strict-mcp-config:0
--verbose:0"
HR_FLAG_SPEC=${HR_FLAG_SPEC//$'\n'/ }
HR_RESUME_EVENTS="SessionStart UserPromptSubmit"
HR_PROCESS='[ /]claude( |$)|/claude/versions/'
HR_PROGRAM='(^|/)claude$|/claude/versions/'

agent_session_id() {
	jq -r '.session_id // empty' 2>/dev/null
}

# Claude keeps sessions per project directory, and resumes by id only from it.
agent_cwd() {
	if [[ -n "${CLAUDE_PROJECT_DIR:-}" ]]; then
		echo "${CLAUDE_PROJECT_DIR}"
	else
		jq -r '.cwd // empty' 2>/dev/null
	fi
}

# A new session has no transcript until its first prompt, and claude --resume
# cannot open it ("No conversation found"). Until then, start a new session.
agent_argv() {
	local transcript
	transcript=$(hr_json '.transcript_path // empty' "$3")
	if [[ "$2" == SessionStart && -n "${transcript}" && ! -s "${transcript}" ]]; then
		RESUME=(claude ${HR_FLAGS[@]+"${HR_FLAGS[@]}"})
	else
		RESUME=(claude ${HR_FLAGS[@]+"${HR_FLAGS[@]}"} --resume "$1")
	fi
}

agent_status() {
	:
}

# Anything printed here would be added to Claude's context.
agent_reply() {
	:
}
