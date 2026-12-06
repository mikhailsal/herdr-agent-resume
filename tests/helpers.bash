# shellcheck shell=bash
# Helpers that decode what a test wrote to its fake terminal; TTY is set by the
# test's setup.
# shellcheck disable=SC2154

# Decode the argv of the 7577 report written to the fake terminal.
reported_argv() {
	local body field arg
	body=$(sed -e $'s/^\e\\]7577;//' -e $'s/\e\\\\$//' "${TTY}" | grep -o 'argv=[^:]*')
	field=${body#argv=}
	IFS=, read -ra parts <<<"${field}"
	for arg in "${parts[@]}"; do
		printf '%s ' "$(printf '%s' "${arg}" | base64 --decode)"
	done
}

reported_cwd() {
	grep -o 'cwd=[^:]*' "${TTY}" | cut -d= -f2- | base64 --decode
}

# The pid a 7577 report names as the agent process.
reported_pid() {
	grep -o $'7577;pid=[0-9]*' "${TTY}" | cut -d= -f2
}

# The 7501 status records written to the fake terminal, one per line.
reported_statuses() {
	tr '\033' '\n' <"${TTY}" | sed -n 's/^]7501;//p'
}
