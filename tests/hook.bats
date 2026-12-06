#!/usr/bin/env bats
# The hook entry point, per agent, with the process and terminal faked.

load helpers

setup() {
	HOOK="${BATS_TEST_DIRNAME}/../bin/herdr-agent-hook"
	RUN="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)/bin/herdr-agent-run"
	TEST_DIR=$(mktemp -d -t herdr-test.XXXXXX)
	TTY="${TEST_DIR}/tty"
	: >"${TTY}"
	export HC_TERMINAL_ID=t99 OSC7577_TOKEN=test-token
	export HR_OWNER_PID=4242 HR_TTY="${TTY}"
	# No title watcher (tests/watch.bats covers it).
	export HR_HC="${TEST_DIR}/no-such-hc" TMPDIR="${TEST_DIR}"
	unset SSH_CONNECTION SSH_CLIENT SSH_TTY CLAUDE_PROJECT_DIR
}

teardown() {
	# Only ever remove the directory this test created.
	if [[ "${TEST_DIR:-}" == */herdr-test.* ]]; then
		rm -rf "${TEST_DIR}"
	fi
}

@test "outside herdr the hook only replies" {
	unset HC_TERMINAL_ID
	run "${HOOK}" cursor beforeSubmitPrompt <<<'{"conversation_id":"c1"}'
	[ "${status}" -eq 0 ]
	[ "${output}" = '{"continue":true}' ]
	[ ! -s "${TTY}" ]
}

@test "an unknown agent is ignored" {
	run "${HOOK}" nope Start <<<'{}'
	[ "${status}" -eq 0 ]
	[ -z "${output}" ]
}

@test "claude: resume command keeps launch flags, prints nothing" {
	export HR_CMDLINE=$'claude\n--dangerously-skip-permissions\n--model\nopus\ndo the thing'
	export CLAUDE_PROJECT_DIR=/work/app
	run "${HOOK}" claude UserPromptSubmit <<<'{"session_id":"s-1","cwd":"/work/app/sub"}'
	[ "${status}" -eq 0 ]
	[ -z "${output}" ]
	[ "$(reported_argv)" = "${RUN} claude claude --dangerously-skip-permissions --model opus --resume s-1 " ]
	[ "$(reported_cwd)" = /work/app ]
}

@test "claude: a new session without a transcript yet restarts claude instead" {
	export HR_CMDLINE=$'claude\n--model\nopus'
	input="{\"session_id\":\"s-3\",\"cwd\":\"/work/app\",\"source\":\"startup\",\"transcript_path\":\"${TEST_DIR}/s-3.jsonl\"}"
	run "${HOOK}" claude SessionStart <<<"${input}"
	[ "$(reported_argv)" = "${RUN} claude claude --model opus " ]
	echo '{"type":"user"}' >"${TEST_DIR}/s-3.jsonl"
	: >"${TTY}"
	run "${HOOK}" claude SessionStart <<<"${input}"
	[ "$(reported_argv)" = "${RUN} claude claude --model opus --resume s-3 " ]
}

@test "claude: the first prompt reports --resume before the transcript is written" {
	export HR_CMDLINE=$'claude'
	run "${HOOK}" claude UserPromptSubmit <<<"{\"session_id\":\"s-4\",\"transcript_path\":\"${TEST_DIR}/s-4.jsonl\"}"
	[ "$(reported_argv)" = "${RUN} claude claude --resume s-4 " ]
}

@test "codex: resumes without the shared server, flags after the subcommand" {
	export HR_CMDLINE=$'node\n/x/bin/codex.js\n--no-daemon\n--yolo\n-m\ngpt-6'
	run "${HOOK}" codex SessionStart <<<'{"session_id":"019a","cwd":"/work/api"}'
	[ "$(reported_argv)" = "${RUN} codex codex resume --no-daemon --yolo -m gpt-6 019a " ]
	[ "$(reported_cwd)" = /work/api ]
}

@test "cursor: reports status and the resume command" {
	export HR_CMDLINE=$'/x/cursor-agent\n--disable-sigusr1\n/x/index.js\n--force'
	run "${HOOK}" cursor beforeSubmitPrompt <<<'{"conversation_id":"c-7","workspace_roots":["/work/web"]}'
	[ "${output}" = '{"continue":true}' ]
	grep -q $'\e]7501;state=working:app=cursor-agent' "${TTY}"
	[ "$(reported_argv)" = "${RUN} cursor cursor-agent --force --resume=c-7 " ]
	[ "$(reported_cwd)" = /work/web ]
}

@test "cursor: stop reports done, error or idle" {
	export HR_CMDLINE=$'/x/cursor-agent\n/x/index.js'
	run "${HOOK}" cursor stop <<<'{"status":"completed"}'
	[ "${output}" = '{}' ]
	grep -q 'state=done' "${TTY}"
	: >"${TTY}"
	"${HOOK}" cursor stop <<<'{"status":"error"}' >/dev/null
	grep -q 'state=error' "${TTY}"
}

@test "agy: keeps SSH variables so its file-based login keeps working" {
	export HR_CMDLINE=$'agy\n--model\nGemini'
	export SSH_CONNECTION=herdr
	run "${HOOK}" agy SessionStart <<<'{"conversationId":"e-3","cwd":"/work/x"}'
	[ "${output}" = '{}' ]
	[ "$(reported_argv)" = "${RUN} agy env SSH_CONNECTION=herdr agy --model Gemini --conversation e-3 " ]
}

@test "agy: only the first model call of a turn reports" {
	export HR_CMDLINE=agy
	run "${HOOK}" agy PreInvocation <<<'{"conversationId":"e-3","invocationNum":2}'
	[ ! -s "${TTY}" ]
	run "${HOOK}" agy PreInvocation <<<'{"conversationId":"e-3","invocationNum":0,"cwd":"","workspacePaths":["/w"]}'
	[ "$(reported_argv)" = "${RUN} agy agy --conversation e-3 " ]
	[ "$(reported_cwd)" = /w ]
}

@test "no session id, no report" {
	run "${HOOK}" claude SessionStart <<<'{}'
	[ ! -s "${TTY}" ]
}

@test "a hook run by another agent does nothing (cursor-agent runs Claude hooks)" {
	export HR_CMDLINE=$'/home/u/.local/bin/cursor-agent\n/home/u/.local/share/cursor-agent/versions/1/index.js'
	run "${HOOK}" claude UserPromptSubmit <<<'{"session_id":"c-7","cwd":"/w"}'
	[ "${status}" -eq 0 ]
	[ ! -s "${TTY}" ]
}

@test "the real claude binary path is recognized" {
	export HR_CMDLINE=$'/home/u/.local/share/claude/versions/2.1.337\n--resume\nold'
	run "${HOOK}" claude SessionStart <<<'{"session_id":"s-2","cwd":"/w"}'
	[ "$(reported_argv)" = "${RUN} claude claude --resume s-2 " ]
}
