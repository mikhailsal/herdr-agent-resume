#!/usr/bin/env bats
# lib/proc.sh: finding the agent process, its terminal and its arguments.
# The first test runs a real process tree; the rest fake what ps prints on
# Linux and on macOS.

setup() {
	ROOT=$(cd "${BATS_TEST_DIRNAME}/.." && pwd)
	# shellcheck source=lib/proc.sh
	source "${ROOT}/lib/proc.sh"
	TEST_DIR=$(mktemp -d -t herdr-test.XXXXXX)
	unset HR_OWNER_PID HR_TTY HR_CMDLINE
}

teardown() {
	# Only ever remove the directory this test created.
	if [[ "${TEST_DIR:-}" == */herdr-test.* ]]; then
		rm -rf "${TEST_DIR}"
	fi
}

@test "a hook finds its agent between the terminal's shell and herdr-core" {
	# herdr-core -> the terminal's shell -> the agent -> the hook. Copies of
	# bash play herdr-core and the agent, so ps names them as the real ones.
	# Every level waits for its child, so none of them is replaced by exec.
	cp "$(command -v bash)" "${TEST_DIR}/herdr-core"
	cp "$(command -v bash)" "${TEST_DIR}/claude"
	cat >"${TEST_DIR}/hook.sh" <<-EOF
		source "${ROOT}/lib/proc.sh"
		owner=\$(hr_owner_pid) || exit 1
		[ "\${owner}" = "\${PPID}" ] || exit 2
		echo "comm=\$(hr_comm_of "\${owner}")"
		echo "args=\$(hr_cmdline_of "\${owner}" | tr '\0' ' ')"
		echo "ps=\$(hr_cmdline_from_ps "\${owner}" | tr '\0' ' ')"
	EOF
	echo "bash '${TEST_DIR}/hook.sh' & wait \$!" >"${TEST_DIR}/agent.sh"
	echo "'${TEST_DIR}/claude' '${TEST_DIR}/agent.sh' --model opus & wait \$!" >"${TEST_DIR}/shell.sh"
	run "${TEST_DIR}/herdr-core" -c "bash '${TEST_DIR}/shell.sh' & wait \$!"
	[ "${status}" -eq 0 ]
	[ "${lines[0]}" = comm=claude ]
	[ "${lines[1]}" = "args=${TEST_DIR}/claude ${TEST_DIR}/agent.sh --model opus " ]
	[ "${lines[2]}" = "ps=${TEST_DIR}/claude ${TEST_DIR}/agent.sh --model opus " ]
}

@test "a process name is the program's file name, even as a full path (macOS)" {
	ps() { echo /Users/me/.local/bin/herdr-core; }
	[ "$(hr_comm_of 1)" = herdr-core ]
	ps() { echo -zsh; }
	hr_is_shell 1
	ps() { echo /bin/zsh; }
	hr_is_shell 1
}

@test "a process without a terminal has none: ? on Linux, ?? on macOS" {
	ps() { echo ' ?'; }
	run hr_tty_of 1
	[ "${status}" -ne 0 ]
	ps() { echo '??'; }
	run hr_tty_of 1
	[ "${status}" -ne 0 ]
	ps() { echo ttys003; }
	[ "$(hr_tty_of 1)" = /dev/ttys003 ]
	ps() { echo pts/7; }
	[ "$(hr_tty_of 1)" = /dev/pts/7 ]
}

@test "without /proc the arguments come from ps, split on spaces, never globbed" {
	ps() { echo "/x/cursor-agent  --model gpt-6 *  do it"; }
	[ "$(hr_cmdline_from_ps 1 | tr '\0' '|')" = "/x/cursor-agent|--model|gpt-6|*|do|it|" ]
	ps() { :; }
	run hr_cmdline_from_ps 1
	[ "${status}" -ne 0 ]
}
