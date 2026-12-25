# shellcheck shell=bash
# What every agent hook does. The caller sets HR_AGENT (claude, codex, cursor,
# agy, freehand) and sources agents/<name>.sh, which supplies:
#   HR_APP            the agent's name in herdr's status (only if HR_STATUS=1)
#   HR_FLAG_SPEC      launch flags to keep on resume (see hr_keep_flags)
#   HR_RESUME_EVENTS  events that carry a session id worth reporting
#   HR_PROCESS        regex the agent process's command line must match
#   HR_PROGRAM        regex for the agent's program (argv[0]), if an agent run
#                     by another one of its kind must not report (hr_is_nested)
#   agent_session_id  JSON on stdin -> session id
#   agent_cwd         JSON on stdin -> directory to resume in
#   agent_argv ID EVENT INPUT  fills RESUME with the resume command
#   agent_status EV   prints the status to report for an event, or nothing
#   agent_interactive ARGS  whether a command line starts the agent itself
#                     rather than a subcommand such as login (if HR_STATUS=1)
#   agent_reply EV    prints what the agent expects on stdout
# and, to have its waits for the user followed in its terminal title,
# HR_TITLE_WATCH=1 and agent_title_status (see lib/watch.sh).

# HR_FLAG_SPEC, HR_RESUME_EVENTS and HR_PROCESS come from the agents/<name>.sh
# file, HR_AGENT from the caller.
# shellcheck disable=SC2154
# shellcheck source=lib/herdr.sh
source "${HR_ROOT:?}/lib/herdr.sh"
# shellcheck source=lib/watch.sh
source "${HR_ROOT}/lib/watch.sh"

HR_STATUS=${HR_STATUS:-0}
HR_PROGRAM=""

hr_json() {
	jq -r "$1" 2>/dev/null <<<"$2"
}

# hr_handle_resume EVENT INPUT
hr_handle_resume() {
	local event=$1 input=$2 id cwd
	id=$(agent_session_id <<<"${input}")
	[[ -n "${id}" ]] || return 0
	cwd=$(agent_cwd <<<"${input}")
	hr_launch_flags "${HR_FLAG_SPEC}"
	hr_ssh_env
	RESUME=()
	agent_argv "${id}" "${event}" "${input}"
	hr_report_resume "${cwd}" "${HR_ROOT}/bin/herdr-agent-run" "${HR_AGENT:?}" "${RESUME[@]}"
}

# hr_started COMMAND...: the user starts the agent through a shell function.
# An agent herdr gets no status from until a hook runs (Cursor after --resume
# runs none until a prompt) shows up as idle at once.
hr_started() {
	hr_in_herdr || return 0
	[[ "${HR_STATUS}" == 1 ]] || return 0
	shift # the command name
	agent_interactive "$@" || return 0
	HR_OWNER_PID=$$ hr_report_status idle "${HR_APP}"
}

# hr_relaunched COMMAND...: herdr has just resumed the agent through
# bin/herdr-agent-run, whose process is about to become the agent. Report the
# same resume command again for that process, before the agent says anything.
hr_relaunched() {
	hr_in_herdr || return 0
	hr_log "relaunched ${HR_AGENT:?} $*"
	HR_OWNER_PID=$$ hr_report_resume "${PWD}" "${HR_ROOT}/bin/herdr-agent-run" "${HR_AGENT}" "$@"
	if [[ "${HR_STATUS}" == 1 ]]; then
		HR_OWNER_PID=$$ hr_report_status idle "${HR_APP}"
	fi
}

# Some agents run other agents' hooks too (cursor-agent runs Claude Code's), so
# a hook only acts when the process that ran it is the agent it is written for.
hr_owner_is_agent() {
	local owner line
	owner=$(hr_owner_pid) || return 1
	line=$(hr_cmdline_of "${owner}" | tr '\0' ' ')
	[[ " ${line}" =~ ${HR_PROCESS} ]]
}

# hr_handle EVENT INPUT
hr_handle() {
	local event=$1 input=$2 state owner
	hr_in_herdr || return 0
	# Find the agent process once; every report below names it.
	owner=$(hr_owner_pid) || return 0
	HR_OWNER_PID=${owner}
	if ! hr_owner_is_agent; then
		hr_log "skip ${HR_APP:-?} ${event}: not run by ${HR_APP:-?}"
		return 0
	fi
	# "codex exec" run by Codex has its own session; the terminal's is the one
	# the user sees.
	if [[ -n "${HR_PROGRAM}" ]] && hr_is_nested "${owner}" "${HR_PROGRAM}"; then
		hr_log "skip ${HR_APP:-?} ${event}: run by a nested ${HR_APP:-?}"
		return 0
	fi
	hr_log "event ${HR_APP:-?} ${event}"
	if [[ "${HR_STATUS}" == 1 ]]; then
		state=$(agent_status "${event}" "${input}")
		if [[ -n "${state}" ]]; then
			hr_report_status "${state}" "${HR_APP}"
		fi
	fi
	if [[ " ${HR_RESUME_EVENTS} " == *" ${event} "* ]]; then
		hr_handle_resume "${event}" "${input}"
		hr_watch_start
	fi
	return 0
}
