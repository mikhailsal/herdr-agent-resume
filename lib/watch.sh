# shellcheck shell=bash
# Waits for the user that no hook reports. Cursor CLI runs no hook when it asks
# a question or waits for an approval (a known Cursor bug), but it puts that in
# its terminal title. A watcher follows the title through `hc events` and
# reports blocked while Cursor waits, then working or idle when the wait ends.
# Everything else stays with the hooks. One watcher per agent process: its
# hooks start it (hr_watch_start), and it exits when the agent does.
#
# The agent file sets HR_TITLE_WATCH=1 and supplies
#   agent_title_status TITLE  sets TITLE_STATUS from the terminal title:
#                             "blocked <kind>", working, idle, or empty when
#                             the title says nothing

# HR_TITLE_WATCH and TITLE_STATUS come from the agents/<name>.sh file.
# shellcheck disable=SC2154

HR_HC=${HR_HC:-hc}
HR_WATCH_LAST=""

# The directory that marks the watcher of an agent process; it holds its pid.
hr_watch_dir() {
	echo "${TMPDIR:-/tmp}/herdr-agent-watch.${UID}.$1"
}

# hr_watch_running OWNER_PID: a watcher already follows this agent process.
hr_watch_running() {
	local pid
	pid=$(cat "$(hr_watch_dir "$1")/pid" 2>/dev/null)
	[[ -n "${pid}" ]] && kill -0 "${pid}" 2>/dev/null
}

# Start the watcher for the agent that ran this hook unless one runs. It gets
# no stdin or stdout, so the agent does not wait for it, and its own session
# where setsid exists, so it outlives the hook.
hr_watch_start() {
	[[ "${HR_TITLE_WATCH:-0}" == 1 ]] || return 0
	command -v "${HR_HC}" >/dev/null 2>&1 || return 0
	local owner
	owner=$(hr_owner_pid) || return 0
	hr_watch_running "${owner}" && return 0
	local -a cmd=("${HR_ROOT}/bin/herdr-agent-watch" "${HR_AGENT:?}")
	if command -v setsid >/dev/null 2>&1; then
		cmd=(setsid "${cmd[@]}")
	fi
	HR_OWNER_PID=${owner} "${cmd[@]}" </dev/null >/dev/null 2>&1 &
}

# Take the watcher's place for OWNER_PID; fails if another watcher has it.
hr_watch_lock() {
	local dir
	dir=$(hr_watch_dir "$1")
	if ! mkdir "${dir}" 2>/dev/null; then
		# A dir without a pid belongs to a watcher that is just starting.
		[[ -s "${dir}/pid" ]] || return 1
		hr_watch_running "$1" && return 1
	fi
	echo "$$" >"${dir}/pid"
}

hr_watch_unlock() {
	local dir
	dir=$(hr_watch_dir "$1")
	[[ "$(cat "${dir}/pid" 2>/dev/null)" == "$$" ]] || return 0
	rm -f "${dir}/pid"
	rmdir "${dir}" 2>/dev/null
}

# hr_watch_title TITLE: report a wait when it starts, and what follows it when
# it ends. Titles that do not start or end a wait are left to the hooks.
hr_watch_title() {
	TITLE_STATUS=""
	agent_title_status "$1"
	[[ -n "${TITLE_STATUS}" && "${TITLE_STATUS}" != "${HR_WATCH_LAST}" ]] || return 0
	case "${TITLE_STATUS}" in
		blocked\ *) hr_report_status blocked "${HR_APP}" "${TITLE_STATUS#blocked }" ;;
		*) [[ "${HR_WATCH_LAST}" != blocked\ * ]] || hr_report_status "${TITLE_STATUS}" "${HR_APP}" ;;
	esac
	HR_WATCH_LAST=${TITLE_STATUS}
}

# The terminal's title from each line of `hc events`: the snapshot it starts
# with and every title change. Other lines, the heartbeat every 15 s among
# them, give an empty line, so the agent is checked at least that often.
HR_WATCH_JQ='if .params.type? == "title" then .params.data.title // ""
elif .terminals? then .terminals[0].title // "" else "" end'

# hr_watch_events OWNER_PID: follow the terminal's titles until the event
# stream ends (0) or the agent exits (1).
hr_watch_events() {
	local title
	while IFS= read -r title; do
		kill -0 "$1" 2>/dev/null || return 1
		hr_watch_title "${title}"
	done < <("${HR_HC}" events --terminal "${HC_TERMINAL_ID:?}" --json 2>/dev/null |
		jq --unbuffered -r "${HR_WATCH_JQ}" 2>/dev/null)
	return 0
}

# hr_watch_run: the watcher's life, for HR_OWNER_PID. The stream ends when
# herdr-core restarts; follow the new one.
hr_watch_run() {
	local owner=${HR_OWNER_PID:?}
	hr_watch_lock "${owner}" || return 0
	# shellcheck disable=SC2064 # owner is fixed for the watcher's life
	trap "hr_watch_unlock ${owner}" EXIT
	while kill -0 "${owner}" 2>/dev/null; do
		hr_watch_events "${owner}" || break
		sleep "${HR_WATCH_RETRY:-2}"
	done
}
