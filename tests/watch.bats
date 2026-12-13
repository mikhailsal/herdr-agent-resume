#!/usr/bin/env bats
# The title watcher (lib/watch.sh) with herdr's event stream faked: a fake hc
# prints the lines of ${EVENTS}, then exits as if herdr-core had restarted.

load helpers

setup() {
	ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
	TEST_DIR=$(mktemp -d -t herdr-test.XXXXXX)
	TTY="${TEST_DIR}/tty"
	EVENTS="${TEST_DIR}/events"
	: >"${TTY}"
	: >"${EVENTS}"
	cat >"${TEST_DIR}/hc" <<-'EOF'
		#!/usr/bin/env bash
		printf '%s\n' "$*" >>"${EVENTS}.calls"
		cat "${EVENTS}"
	EOF
	chmod +x "${TEST_DIR}/hc"
	export HR_ROOT="${ROOT}" HR_HC="${TEST_DIR}/hc" HR_WATCH_RETRY=0.1
	export HC_TERMINAL_ID=t99 HR_TTY="${TTY}" EVENTS TMPDIR="${TEST_DIR}"
	export HR_OWNER_PID=4242 OSC7577_TOKEN=test-token
	OWNER=""
}

teardown() {
	if [[ -n "${OWNER}" ]]; then
		kill "${OWNER}" 2>/dev/null || true
	fi
	# Only ever remove the directory this test created.
	if [[ "${TEST_DIR:-}" == */herdr-test.* ]]; then
		rm -rf "${TEST_DIR}"
	fi
}

# The stream starts with a snapshot of the terminal, then one line per change.
snapshot() {
	printf '{"channel":null,"seq":1,"terminals":[{"address":"t99","title":"%s"}]}\n' "$1" >>"${EVENTS}"
}

title() {
	printf '{"jsonrpc":"2.0","method":"event","params":{"data":{"title":"%s"},"seq":2,"terminal":"t99","type":"title"}}\n' "$1" >>"${EVENTS}"
}

heartbeat() {
	printf '{"jsonrpc":"2.0","method":"heartbeat","params":{"seq":3}}\n' >>"${EVENTS}"
}

# Follow ${EVENTS} once, as the watcher of a live agent (this test's shell).
follow() {
	run bash -c 'source "${HR_ROOT}/lib/agent.sh"; source "${HR_ROOT}/agents/cursor.sh"
		hr_watch_events "$$"'
	[ "${status}" -eq 0 ]
}

# An agent process that is not this test's child, so it leaves no zombie.
start_owner() {
	OWNER=$(bash -c 'sleep 60 </dev/null >/dev/null 2>&1 & echo $!')
}

# wait_until COMMAND...: up to 5 s.
wait_until() {
	local i
	for ((i = 0; i < 50; i++)); do
		"$@" && return 0
		sleep 0.1
	done
	return 1
}

@test "a question shows as blocked until Cursor works again" {
	snapshot "Fix login - ⏳ Working ···"
	title "Fix login - ⏳ Working .··"
	title "Fix login - ❓ Waiting for you"
	heartbeat
	title "Fix login - ⏳ Working ···"
	title "Fix login - ⌨️ Running shell command"
	title "Fix login - ✅ Ready"
	follow
	[ "$(reported_statuses)" = $'state=blocked:kind=question:app=cursor-agent\nstate=working:app=cursor-agent' ]
}

@test "an approval shows as blocked; cancelling it shows idle" {
	snapshot "Deploy - 🧭 Planning"
	title "Deploy - 🔐 Waiting for confirmation"
	title "Deploy - ✅ Ready"
	follow
	[ "$(reported_statuses)" = $'state=blocked:kind=permission:app=cursor-agent\nstate=idle:app=cursor-agent' ]
}

@test "titles without a wait are left to the hooks" {
	snapshot "Fix login - ✅ Ready"
	title "Fix login - ⏳ Working ···"
	title "Fix login - ⏳ Working"
	title "Fix login"
	title "Fix login - Ready"
	follow
	[ ! -s "${TTY}" ]
}

@test "titles without emoji are read too" {
	snapshot "Fix login - Waiting for you"
	title "Fix login - Working"
	follow
	[ "$(reported_statuses)" = $'state=blocked:kind=question:app=cursor-agent\nstate=working:app=cursor-agent' ]
}

@test "one watcher per agent, which exits with the agent" {
	start_owner
	heartbeat
	HR_OWNER_PID=${OWNER} "${ROOT}/bin/herdr-agent-watch" cursor &
	local watcher=$! dir="${TEST_DIR}/herdr-agent-watch.${UID}.${OWNER}"
	wait_until test -s "${dir}/pid"
	[ "$(cat "${dir}/pid")" = "${watcher}" ]
	# A second one sees the first and leaves.
	HR_OWNER_PID=${OWNER} run "${ROOT}/bin/herdr-agent-watch" cursor
	[ "${status}" -eq 0 ]
	[ "$(cat "${dir}/pid")" = "${watcher}" ]
	grep -q '^events --terminal t99 --json$' "${EVENTS}.calls"
	kill "${OWNER}"
	wait "${watcher}"
	[ ! -e "${dir}" ]
}

@test "a watcher whose pid is gone is replaced" {
	start_owner
	local dir="${TEST_DIR}/herdr-agent-watch.${UID}.${OWNER}"
	mkdir "${dir}"
	echo 999999 >"${dir}/pid"
	HR_OWNER_PID=${OWNER} "${ROOT}/bin/herdr-agent-watch" cursor &
	local watcher=$!
	wait_until grep -qx "${watcher}" "${dir}/pid"
	kill "${OWNER}"
	wait "${watcher}"
	[ ! -e "${dir}" ]
}

@test "a Cursor prompt starts the watcher once; other agents start none" {
	start_owner
	local dir="${TEST_DIR}/herdr-agent-watch.${UID}.${OWNER}"
	export HR_OWNER_PID=${OWNER} HR_RUNNER_PID=${OWNER}
	HR_CMDLINE=/x/claude run "${ROOT}/bin/herdr-agent-hook" claude UserPromptSubmit <<<'{"session_id":"s1"}'
	grep -q '7577;' "${TTY}"
	[ ! -e "${dir}" ]
	export HR_CMDLINE=$'/home/u/.local/bin/cursor-agent\n/home/u/.local/share/cursor-agent/versions/1/index.js'
	run "${ROOT}/bin/herdr-agent-hook" cursor beforeSubmitPrompt <<<'{"conversation_id":"c-7"}'
	[ "${output}" = '{"continue":true}' ]
	wait_until test -s "${dir}/pid"
	local watcher
	watcher=$(cat "${dir}/pid")
	run "${ROOT}/bin/herdr-agent-hook" cursor beforeSubmitPrompt <<<'{"conversation_id":"c-7"}'
	sleep 0.3
	[ "$(cat "${dir}/pid")" = "${watcher}" ]
	kill "${OWNER}"
	wait_until test ! -e "${dir}"
}

@test "without hc no watcher starts" {
	start_owner
	export HR_OWNER_PID=${OWNER} HR_HC="${TEST_DIR}/no-such-hc"
	export HR_CMDLINE=$'/x/cursor-agent\n/x/index.js'
	run "${ROOT}/bin/herdr-agent-hook" cursor beforeSubmitPrompt <<<'{"conversation_id":"c-7"}'
	sleep 0.3
	[ ! -e "${TEST_DIR}/herdr-agent-watch.${UID}.${OWNER}" ]
}
