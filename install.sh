#!/usr/bin/env bash
# Wire herdr-agent-hook into the agents installed for this user, or remove it.
#   ./install.sh               install (safe to run again)
#   ./install.sh --uninstall   remove every entry this script added
# Each config file is backed up next to itself before it is changed.
set -euo pipefail

ROOT=$(cd -P "$(dirname "$0")" && pwd)
HOOK="${ROOT}/bin/herdr-agent-hook"
RUN="${ROOT}/bin/herdr-agent-run"
STAMP=$(date +%Y%m%d-%H%M%S)
MODE=install
BEGIN="# >>> herdr-agent-resume >>>"
END="# <<< herdr-agent-resume <<<"

# Our entries are recognized by the hook's file name; herdr-7501.sh is the
# Cursor status hook this project replaces. Freehand also takes bare strings.
# shellcheck disable=SC2016
OURS='def ours: (if type == "string" then . else .command // "" end) | test("herdr-agent-hook|herdr-7501\\.sh");'

usage() {
	sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'
}

say() {
	printf '%s\n' "$*"
}

# edit_json FILE JQ-PROGRAM [jq args...]: rewrite FILE through jq, with backup.
edit_json() {
	local file=$1 program=$2 tmp
	shift 2
	mkdir -p "$(dirname "${file}")"
	[[ -s "${file}" ]] || echo '{}' >"${file}"
	tmp=$(mktemp)
	jq "$@" "${OURS} ${program}" "${file}" >"${tmp}"
	if cmp -s "${tmp}" "${file}"; then
		rm -f "${tmp}"
		return 0
	fi
	cp -p "${file}" "${file}.bak-herdr-agent-resume-${STAMP}"
	cat "${tmp}" >"${file}"
	rm -f "${tmp}"
}

# Claude Code and Codex share a format:
#   {"hooks": {"Event": [{"matcher": "...", "hooks": [{"type": "command", "command": "..."}]}]}}
nested_hooks() {
	local file=$1 agent=$2
	shift 2
	local events
	events=$(printf '%s\n' "$@" | jq -R . | jq -sc .)
	# shellcheck disable=SC2016
	edit_json "${file}" '
		.hooks = ((.hooks // {}) | with_entries(
			.value |= (map(.hooks |= map(select(ours | not))) | map(select((.hooks | length) > 0)))
		) | with_entries(select((.value | length) > 0)))
		| if $mode == "install" then
			reduce $events[] as $e (.;
				.hooks[$e] += [{hooks: [{type: "command", command: "\($hook) \($agent) \($e)"}]}])
		  else . end
		| if .hooks == {} then del(.hooks) else . end' \
		--arg mode "${MODE}" --arg hook "${HOOK}" --arg agent "${agent}" --argjson events "${events}"
}

# Cursor: {"version": 1, "hooks": {"event": [{"command": "..."}]}}
cursor_hooks() {
	local file=$1
	local events='["sessionStart","sessionEnd","beforeSubmitPrompt","postToolUse","postToolUseFailure","stop"]'
	# shellcheck disable=SC2016
	edit_json "${file}" '
		.version = (.version // 1)
		| .hooks = ((.hooks // {}) | with_entries(.value |= map(select(ours | not)))
			| with_entries(select((.value | length) > 0)))
		| if $mode == "install" then
			reduce $events[] as $e (.; .hooks[$e] += [{command: "\($hook) cursor \($e)"}])
		  else . end' \
		--arg mode "${MODE}" --arg hook "${HOOK}" --argjson events "${events}"
}

# Antigravity: named groups, {"name": {"Event": [{"type": "command", "command": "..."}]}}
agy_hooks() {
	local file=$1
	# shellcheck disable=SC2016
	edit_json "${file}" '
		del(.["herdr-agent-resume"])
		| if $mode == "install" then
			.["herdr-agent-resume"] = {
				SessionStart: [{type: "command", command: "\($hook) agy SessionStart"}],
				PreInvocation: [{type: "command", command: "\($hook) agy PreInvocation"}]
			}
		  else . end' \
		--arg mode "${MODE}" --arg hook "${HOOK}"
}

# Freehand: {"hooks": {"event": "command" | {"command": "..."} | [either, ...]}}
freehand_hooks() {
	local file=$1
	# shellcheck disable=SC2016
	edit_json "${file}" '
		def list: if type == "array" then . else [.] end;
		.hooks = ((.hooks // {}) | with_entries(
			if (.value | list | any(ours)) then .value |= (list | map(select(ours | not))) else . end
		) | with_entries(select(.value != [])))
		| if $mode == "install" then
			reduce ("on_session_start", "post_turn") as $e (.;
				.hooks[$e] = ((.hooks[$e] // [] | list) + ["\($hook) freehand \($e)"]))
		  else . end
		| if .hooks == {} then del(.hooks) else . end' \
		--arg mode "${MODE}" --arg hook "${HOOK}"
}

# Shell functions for herdr terminals, one for each installed agent that needs
# one; main fills this in.
RC_LINES=()

# The shell startup files that get them: .bashrc, and .zshrc for zsh users
# (zsh is the default shell on macOS).
rc_files() {
	echo .bashrc
	if [[ -f "${HOME}/.zshrc" || "${SHELL:-}" == */zsh ]]; then
		echo .zshrc
	fi
}

# rc_block FILE: write the marked block of RC_LINES into FILE, or remove it.
rc_block() {
	local file=$1 tmp want=0
	[[ "${MODE}" == install && ${#RC_LINES[@]} -gt 0 ]] && want=1
	if [[ ! -f "${file}" ]]; then
		((want)) || return 0
		: >"${file}"
	fi
	tmp=$(mktemp)
	awk -v b="${BEGIN}" -v e="${END}" '$0 == b { skip = 1 } !skip { print } $0 == e { skip = 0 }' "${file}" >"${tmp}"
	if ((want)); then
		{
			# shellcheck disable=SC2016
			printf '%s\n' "${BEGIN}" '# Only in herdr terminals:' 'if [ -n "${HC_TERMINAL_ID:-}" ]; then'
			printf '  %s\n' "${RC_LINES[@]}"
			printf '%s\n' 'fi' "${END}"
		} >>"${tmp}"
	fi
	if ! cmp -s "${tmp}" "${file}"; then
		cp -p "${file}" "${file}.bak-herdr-agent-resume-${STAMP}"
		cat "${tmp}" >"${file}"
	fi
	rm -f "${tmp}"
}

# The file a path finally points to (readlink -f is missing on older macOS).
real_path() {
	local path=$1 link
	while [[ -L "${path}" ]]; do
		link=$(readlink "${path}")
		[[ "${link}" == /* ]] || link="$(dirname "${path}")/${link}"
		path=${link}
	done
	echo "${path}"
}

# Cursor runs no hook after --resume until a prompt, so herdr would not see it
# as an agent until then: start it through herdr-agent-run, which says so.
# Its command is also called `agent`; wrap that name only if it is Cursor's.
cursor_functions() {
	local name agent_path
	agent_path=$(command -v agent 2>/dev/null || true)
	RC_LINES+=('# Cursor runs no hook after --resume until a prompt; show it in herdr at once.')
	for name in cursor-agent agent; do
		if [[ "${name}" == agent && "$(real_path "${agent_path:-/nonexistent}")" != */cursor-agent* ]]; then
			continue
		fi
		RC_LINES+=("${name}() { '${RUN}' --start cursor ${name} \"\$@\"; }")
	done
}

main() {
	case "${1:-}" in
		"") ;;
		--uninstall) MODE=uninstall ;;
		-h | --help)
			usage
			return 0
			;;
		*)
			usage >&2
			return 2
			;;
	esac
	if [[ "${HOOK}" == *[[:space:]]* ]]; then
		say "The repository path must not contain spaces: ${ROOT}" >&2
		return 1
	fi
	command -v jq >/dev/null || {
		say "jq is required" >&2
		return 1
	}
	chmod +x "${HOOK}" "${RUN}"

	if [[ -d "${HOME}/.claude" ]]; then
		nested_hooks "${HOME}/.claude/settings.json" claude SessionStart UserPromptSubmit
		say "Claude Code: ${MODE} done (~/.claude/settings.json)"
	fi
	if [[ -d "${HOME}/.codex" ]]; then
		nested_hooks "${HOME}/.codex/hooks.json" codex SessionStart UserPromptSubmit
		say "Codex: ${MODE} done (~/.codex/hooks.json)"
		[[ "${MODE}" == uninstall ]] || say "  Codex asks once to trust the new hooks: choose \"Trust all and continue\"."
		# shellcheck disable=SC2016
		RC_LINES+=('# Codex runs hooks inside herdr only without its shared background server.'
			'codex() { command codex --no-daemon "$@"; }')
	fi
	if [[ -d "${HOME}/.cursor" ]]; then
		cursor_hooks "${HOME}/.cursor/hooks.json"
		say "Cursor CLI: ${MODE} done (~/.cursor/hooks.json)"
		cursor_functions
	fi
	if [[ -d "${HOME}/.gemini" ]]; then
		agy_hooks "${HOME}/.gemini/config/hooks.json"
		say "Antigravity CLI: ${MODE} done (~/.gemini/config/hooks.json)"
		# shellcheck disable=SC2016
		RC_LINES+=('# agy keeps its login in a file, not the desktop keyring, when it sees SSH.'
			'agy() { SSH_CONNECTION="${SSH_CONNECTION:-herdr}" command agy "$@"; }')
	fi
	if [[ -d "${HOME}/.freehand" ]]; then
		freehand_hooks "${HOME}/.freehand/config.json"
		say "Freehand: ${MODE} done (~/.freehand/config.json)"
	fi
	local rc shown=""
	while IFS= read -r rc; do
		rc_block "${HOME}/${rc}"
		shown+="${shown:+, }~/${rc}"
	done < <(rc_files)
	say "Shell functions for herdr terminals: ${MODE} done (${shown})"
	say "Restart running agents to pick this up."
}

main "$@"
