#!/usr/bin/env bats
# bin/herdr-agent-run: what herdr runs to resume an agent.

load helpers

setup() {
	RUN="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)/bin/herdr-agent-run"
	TEST_DIR=$(mktemp -d -t herdr-test.XXXXXX)
	TTY="${TEST_DIR}/tty"
	: >"${TTY}"
	export HC_TERMINAL_ID=t99 OSC7577_TOKEN=test-token HR_TTY="${TTY}"
	unset HR_OWNER_PID SSH_CONNECTION SSH_CLIENT SSH_TTY
	# The "agent": prints its pid and arguments.
	AGENT="${TEST_DIR}/agent"
	printf '#!/bin/sh\necho "$$ $*"\n' >"${AGENT}"
	chmod +x "${AGENT}"
}

teardown() {
	# Only ever remove the directory this test created.
	if [[ "${TEST_DIR:-}" == */herdr-test.* ]]; then
		rm -rf "${TEST_DIR}"
	fi
}

@test "reports the resume command for its own process, then becomes the agent" {
	cd "${TEST_DIR}"
	run "${RUN}" codex "${AGENT}" resume --no-daemon 019a
	[ "${status}" -eq 0 ]
	[ "${output#* }" = "resume --no-daemon 019a" ]
	# exec keeps the pid, so the report names the agent's own process.
	[ "$(reported_pid)" = "${output%% *}" ]
	[ "$(reported_argv)" = "${RUN} codex ${AGENT} resume --no-daemon 019a " ]
	[ "$(reported_cwd)" = "${TEST_DIR}" ]
}

@test "cursor: also shows the agent as idle right away" {
	run "${RUN}" cursor "${AGENT}" --resume=c-7
	[ "${status}" -eq 0 ]
	grep -q $'\e]7501;state=idle:app=cursor-agent' "${TTY}"
	[ "$(reported_argv)" = "${RUN} cursor ${AGENT} --resume=c-7 " ]
}

@test "outside herdr it only runs the command" {
	unset HC_TERMINAL_ID
	run "${RUN}" claude "${AGENT}" --resume s-1
	[ "${output#* }" = "--resume s-1" ]
	[ ! -s "${TTY}" ]
}

@test "an unknown agent still runs, with nothing reported" {
	run "${RUN}" nope "${AGENT}" x
	[ "${output#* }" = x ]
	[ ! -s "${TTY}" ]
}

@test "without a command it fails with usage" {
	run "${RUN}" codex
	[ "${status}" -eq 2 ]
	[[ "${output}" == usage:* ]]
}
