#!/usr/bin/env bats
# lib/proc.sh: finding the agent process, its terminal and its arguments.
# The first test runs a real process tree; the rest fake /proc, or what ps
# prints on Linux and on macOS.

setup() {
	ROOT=$(cd "${BATS_TEST_DIRNAME}/.." && pwd)
	# shellcheck source=lib/proc.sh
	source "${ROOT}/lib/proc.sh"
	TEST_DIR=$(mktemp -d -t herdr-test.XXXXXX)
	unset HR_OWNER_PID HR_RUNNER_PID HR_TTY HR_CMDLINE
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
		# Without /proc (macOS) ps finds the same process.
		[ "\$(HR_PROC=/nonexistent hr_owner_pid)" = "\${owner}" ] || exit 3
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

@test "a variable the agent hides from its hooks is read from the terminal's shell" {
	[ -r /proc/self/environ ] || skip "no /proc here"
	# herdr-core -> the terminal's shell -> the agent, without the variable -> the hook
	cp "$(command -v bash)" "${TEST_DIR}/herdr-core"
	cat >"${TEST_DIR}/hook.sh" <<-EOF
		source "${ROOT}/lib/proc.sh"
		[ -z "\${HR_TEST_HIDDEN:-}" ] || exit 1
		owner=\$(hr_owner_pid) || exit 2
		root=\$(hr_root_pid "\${owner}") || exit 3
		[ "\$(hr_parent_of "\${owner}")" = "\${root}" ] || exit 4
		[ "\$(hr_root_pid "\${root}")" = "\${root}" ] || exit 5
		hr_environ_of "\${owner}" HR_TEST_HIDDEN && exit 6
		hr_environ_of "\${root}" HR_TEST_HIDDEN
	EOF
	echo "bash '${TEST_DIR}/hook.sh' & wait \$!" >"${TEST_DIR}/agent.sh"
	echo "env -u HR_TEST_HIDDEN bash '${TEST_DIR}/agent.sh' & wait \$!" >"${TEST_DIR}/shell.sh"
	HR_TEST_HIDDEN="a=b c" run "${TEST_DIR}/herdr-core" -c "bash '${TEST_DIR}/shell.sh' & wait \$!"
	[ "${status}" -eq 0 ]
	[ "${output}" = "a=b c" ]
}

@test "an agent started by another agent in the terminal is nested" {
	# herdr-core -> shell -> codex [-> shell -> codex] -> shell -> the hook
	cp "$(command -v bash)" "${TEST_DIR}/herdr-core"
	cp "$(command -v bash)" "${TEST_DIR}/codex"
	cat >"${TEST_DIR}/hook.sh" <<-EOF
		source "${ROOT}/lib/proc.sh"
		[ "\$(hr_comm_of "\$(hr_runner_pid)")" = codex ] || exit 1
		owner=\$(hr_owner_pid) || exit 2
		hr_is_nested "\${owner}" '(^|/)codex\$' && echo nested || echo top
	EOF
	echo "bash '${TEST_DIR}/hook.sh' & wait \$!" >"${TEST_DIR}/runs-hook.sh"
	echo "'${TEST_DIR}/codex' '${TEST_DIR}/runs-hook.sh' & wait \$!" >"${TEST_DIR}/runs-codex.sh"
	echo "bash '${TEST_DIR}/runs-codex.sh' & wait \$!" >"${TEST_DIR}/outer.sh"
	echo "'${TEST_DIR}/codex' '${TEST_DIR}/outer.sh' & wait \$!" >"${TEST_DIR}/shell.sh"
	run "${TEST_DIR}/herdr-core" -c "bash '${TEST_DIR}/runs-codex.sh' & wait \$!"
	[ "${output}" = top ]
	run "${TEST_DIR}/herdr-core" -c "bash '${TEST_DIR}/shell.sh' & wait \$!"
	[ "${output}" = nested ]
}

@test "/proc: parent, name and terminal, whatever the process name holds" {
	local proc="${TEST_DIR}/proc"
	export HR_PROC="${proc}"
	mkdir -p "${proc}/42" "${proc}/43" "${proc}/44"
	# pts/7 is major 136, minor 7; pts/300 is major 137, minor 44.
	echo '42 (my (odd) agent) S 17 42 42 34823 42 4194560 0' >"${proc}/42/stat"
	echo 'my (odd) agent' >"${proc}/42/comm"
	echo '43 (x) S 42 43 43 35116 43 0' >"${proc}/43/stat"
	echo '44 (x) S 42 44 44 0 -1 0' >"${proc}/44/stat"
	[ "$(hr_parent_of 42)" = 17 ]
	[ "$(hr_comm_of 42)" = "my (odd) agent" ]
	[ "$(hr_tty_of 42)" = /dev/pts/7 ]
	[ "$(hr_tty_of 43)" = /dev/pts/300 ]
	# No terminal in /proc: ps has the last word.
	ps() { echo ' ?'; }
	run hr_tty_of 44
	[ "${status}" -ne 0 ]
}

@test "a process name is the program's file name, even as a full path (macOS)" {
	export HR_PROC="${TEST_DIR}/no-proc"
	ps() { echo /Users/me/.local/bin/herdr-core; }
	[ "$(hr_comm_of 1)" = herdr-core ]
	ps() { echo -zsh; }
	hr_is_shell 1
	ps() { echo /bin/zsh; }
	hr_is_shell 1
}

@test "a process without a terminal has none: ? on Linux, ?? on macOS" {
	export HR_PROC="${TEST_DIR}/no-proc"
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
	export HR_PROC="${TEST_DIR}/no-proc"
	ps() { echo "/x/cursor-agent  --model gpt-6 *  do it"; }
	[ "$(hr_cmdline_from_ps 1 | tr '\0' '|')" = "/x/cursor-agent|--model|gpt-6|*|do|it|" ]
	ps() { :; }
	run hr_cmdline_from_ps 1
	[ "${status}" -ne 0 ]
}
