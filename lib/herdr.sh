# shellcheck shell=bash
# Reports to herdr-core over the agent's terminal:
#   OSC 7501  the agent's status (idle, working, done, blocked, error)
#   OSC 7577  the command that resumes the agent after a reboot or core restart
# Wire format of 7577: crates/herdr-core/src/resume/protocol.rs in herdr-core.

# HR_FLAGS and HR_ENV are read by the agents/<name>.sh files.
# shellcheck disable=SC2034
# shellcheck source=lib/proc.sh
source "${HR_ROOT:?}/lib/proc.sh"

HR_ESC=$'\e'
HR_ST=$'\e\\'

hr_in_herdr() {
	[[ -n "${HC_TERMINAL_ID:-}" ]]
}

hr_log() {
	[[ -n "${HR_DEBUG_LOG:-}" ]] || return 0
	printf '%s %s\n' "$(date +%T)" "$*" >>"${HR_DEBUG_LOG}" 2>/dev/null || true
}

# GNU base64 wraps long output and BSD base64 has no -w, so drop the newlines.
hr_b64() {
	printf '%s' "$1" | base64 | tr -d '\n'
}

# SHA-256 of stdin as "<hex> ...": sha256sum where there is one, else
# shasum, which macOS has.
hr_sha256() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum
	else
		shasum -a 256
	fi
}

# hr_token OWNER_PID: the token herdr-core gave this terminal for its reports.
# Codex 0.176 and later keep it to themselves: they report their own resume
# command, though not with --yolo and some other flags, and start their hooks
# without the token. The terminal's shell was started with it, so it is there.
hr_token() {
	local root
	if [[ -n "${OSC7577_TOKEN:-}" ]]; then
		echo "${OSC7577_TOKEN}"
		return 0
	fi
	root=$(hr_root_pid "$1") || return 1
	hr_environ_of "${root}" OSC7577_TOKEN
}

# hr_mac BODY TOKEN: sha256(body ":" token), hex. Authenticates a report to
# herdr-core.
hr_mac() {
	local sum
	sum=$(printf '%s:%s' "$1" "$2" | hr_sha256)
	echo "${sum%% *}"
}

# hr_resume_body OWNER_PID TIME CWD ARG... prints the report body, without mac.
hr_resume_body() {
	local pid=$1 time=$2 cwd=$3 arg body
	shift 3
	local -a encoded=()
	for arg in "$@"; do
		encoded+=("$(hr_b64 "${arg}")")
	done
	body="pid=${pid}:time=${time}:argv=$(
		IFS=,
		echo "${encoded[*]}"
	)"
	if [[ -n "${cwd}" ]]; then
		body+=":cwd=$(hr_b64 "${cwd}")"
	fi
	echo "${body}"
}

# Write one escape sequence to the owner's terminal in a single write.
hr_send() {
	local tty=$1 payload=$2
	{ printf '%s' "${payload}" >>"${tty}"; } 2>/dev/null
}

# hr_report_resume CWD ARG... tells herdr how to resume this agent.
hr_report_resume() {
	local cwd=$1 owner tty token body
	shift
	[[ $# -gt 0 ]] || return 0
	owner=$(hr_owner_pid) || return 0
	tty=$(hr_tty_of "${owner}") || return 0
	if ! token=$(hr_token "${owner}") || [[ -z "${token}" ]]; then
		hr_log "no resume report: no token for owner=${owner}"
		return 0
	fi
	body=$(hr_resume_body "${owner}" "$(date +%s)" "${cwd}" "$@")
	hr_log "resume owner=${owner} tty=${tty} argv=$* cwd=${cwd}"
	hr_send "${tty}" "${HR_ESC}]7577;${body}:mac=$(hr_mac "${body}" "${token}")${HR_ST}"
}

# hr_report_status STATE APP [KIND] sets the agent's status in herdr. KIND
# says what a blocked agent waits for: permission, question or auth.
hr_report_status() {
	local owner tty record="state=$1"
	[[ -z "${3:-}" ]] || record+=":kind=$3"
	owner=$(hr_owner_pid) || return 0
	tty=$(hr_tty_of "${owner}") || return 0
	hr_log "status owner=${owner} tty=${tty} ${record} app=$2"
	hr_send "${tty}" "${HR_ESC}]7501;${record}:app=$2${HR_ST}"
}

# Flags the agent was started with that are worth keeping on resume.
# hr_launch_flags SPEC fills the array HR_FLAGS.
hr_launch_flags() {
	HR_FLAGS=()
	local owner arg
	owner=$(hr_owner_pid) || return 0
	local -a cmdline=()
	# Not mapfile: macOS has bash 3.2. The last argument may lack its NUL.
	while IFS= read -r -d '' arg || [[ -n "${arg}" ]]; do
		cmdline+=("${arg}")
	done < <(hr_cmdline_of "${owner}")
	[[ ${#cmdline[@]} -gt 0 ]] || return 0
	while IFS= read -r -d '' arg; do
		HR_FLAGS+=("${arg}")
	done < <(hr_keep_flags "$1" "${cmdline[@]}")
}

# Variables that make a program believe it runs over SSH, kept on resume so
# that, for example, agy keeps using its file-based login.
hr_ssh_env() {
	local name
	HR_ENV=()
	for name in SSH_CONNECTION SSH_CLIENT SSH_TTY; do
		if [[ -n "${!name:-}" ]]; then
			HR_ENV+=("${name}=${!name}")
		fi
	done
}
