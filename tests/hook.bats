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
	export HR_OWNER_PID=4242 HR_RUNNER_PID=4242 HR_TTY="${TTY}"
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

@test "codex: without the token in its hooks (0.176 on) it comes from the terminal's shell" {
	local proc="${TEST_DIR}/proc"
	# herdr-core (10) -> the terminal's shell (20) -> codex (4242)
	mkdir -p "${proc}/10" "${proc}/20" "${proc}/4242"
	echo herdr-core >"${proc}/10/comm"
	echo '20 (bash) S 10 20 20 34823 20 0' >"${proc}/20/stat"
	echo bash >"${proc}/20/comm"
	printf 'PATH=/bin\0NOT_OSC7577_TOKEN=x\0OSC7577_TOKEN=shell-token\0' >"${proc}/20/environ"
	echo '4242 (codex) S 20 4242 20 34823 4242 0' >"${proc}/4242/stat"
	export HR_PROC="${proc}" HR_CMDLINE=$'/x/bin/codex\n--no-daemon\n--yolo'
	unset OSC7577_TOKEN
	run "${HOOK}" codex UserPromptSubmit <<<'{"session_id":"019b","cwd":"/work/api"}'
	[ "${status}" -eq 0 ]
	[ -z "${output}" ]
	[ "$(reported_argv)" = "${RUN} codex codex resume --no-daemon --yolo 019b " ]
	[ "$(reported_pid)" = 4242 ]
	# Signed with the shell's token.
	body=$(sed -e $'s/^\e\\]7577;//' -e 's/:mac=.*//' "${TTY}")
	mac=$(printf '%s:shell-token' "${body}" | { sha256sum 2>/dev/null || shasum -a 256; })
	grep -q ":mac=${mac%% *}" "${TTY}"
}

@test "an agent run by another one of its kind reports nothing (codex exec in Codex)" {
	local proc="${TEST_DIR}/proc"
	# fake_proc PID PARENT COMM ARG...
	fake_proc() {
		mkdir -p "${proc}/$1"
		echo "$1 ($3) S $2 $1 $1 34823 $1 0" >"${proc}/$1/stat"
		echo "$3" >"${proc}/$1/comm"
		printf '%s\0' "${@:4}" >"${proc}/$1/cmdline"
	}
	export HR_PROC="${proc}"
	fake_proc 4242 20 codex /x/bin/codex --no-daemon --yolo
	fake_proc 50 4242 bash bash -c "codex exec review"
	fake_proc 60 50 codex /x/bin/codex exec review
	HR_RUNNER_PID=60 run "${HOOK}" codex UserPromptSubmit <<<'{"session_id":"inner"}'
	[ "${status}" -eq 0 ]
	[ ! -s "${TTY}" ]
	# Started by the outer agent without a shell in between.
	fake_proc 60 4242 codex codex exec review
	HR_RUNNER_PID=60 run "${HOOK}" codex UserPromptSubmit <<<'{"session_id":"inner"}'
	[ ! -s "${TTY}" ]
	run "${HOOK}" codex UserPromptSubmit <<<'{"session_id":"outer"}'
	[ "$(reported_argv)" = "${RUN} codex codex resume --no-daemon --yolo outer " ]
	# claude -p in Claude.
	: >"${TTY}"
	fake_proc 4242 20 claude claude --model opus
	fake_proc 60 50 claude /x/.local/share/claude/versions/2.1.0 -p review
	HR_RUNNER_PID=60 run "${HOOK}" claude UserPromptSubmit <<<'{"session_id":"inner"}'
	[ ! -s "${TTY}" ]
	# The npm launcher on an older Node stays the parent of the real Codex.
	fake_proc 4242 20 node node /x/bin/codex --yolo
	fake_proc 60 4242 codex /x/vendor/bin/codex --yolo
	HR_RUNNER_PID=60 run "${HOOK}" codex UserPromptSubmit <<<'{"session_id":"s-9"}'
	[ "$(reported_argv)" = "${RUN} codex codex resume --no-daemon --yolo s-9 " ]
}

@test "codex: no token anywhere, no report and no output" {
	unset OSC7577_TOKEN
	export HR_PROC="${TEST_DIR}/no-proc" HR_CMDLINE=$'/x/bin/codex\n--yolo'
	run "${HOOK}" codex UserPromptSubmit <<<'{"session_id":"019b","cwd":"/work/api"}'
	[ "${status}" -eq 0 ]
	[ -z "${output}" ]
	[ ! -s "${TTY}" ]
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

@test "freehand: reports the session on screen, without launch flags" {
	export HR_CMDLINE=$'/x/freehand-ai/bin/python\n/x/bin/freehand\n--model\nm-1\nfix the test'
	run "${HOOK}" freehand on_session_start <<<'{"event":"on_session_start","session":"20261213-072909-8e8026","cwd":"/work/x"}'
	[ "${status}" -eq 0 ]
	[ -z "${output}" ]
	[ "$(reported_argv)" = "${RUN} freehand freehand --resume 20261213-072909-8e8026 " ]
	[ "$(reported_cwd)" = /work/x ]
	: >"${TTY}"
	run "${HOOK}" freehand post_turn <<<'{"event":"post_turn","session":"s-2","cwd":"/work/x","status":"replied"}'
	[ "$(reported_argv)" = "${RUN} freehand freehand --resume s-2 " ]
	# Its other hooks are not ours.
	: >"${TTY}"
	run "${HOOK}" freehand pre_bash <<<'{"event":"pre_bash","session":"s-2","cwd":"/work/x"}'
	[ "${status}" -eq 0 ]
	[ ! -s "${TTY}" ]
}

@test "freehand: -p and web sessions are not on screen and report nothing" {
	for args in $'-p\nreview' $'--print=review' $'--json\n-p\n-' $'web\n--no-open'; do
		HR_CMDLINE=$'/x/python\n/x/bin/freehand\n'"${args}" \
			run "${HOOK}" freehand on_session_start <<<'{"session":"s-3","cwd":"/work/x"}'
		[ "${status}" -eq 0 ]
		[ ! -s "${TTY}" ]
	done
	# freehand -p run by the Freehand on screen.
	local proc="${TEST_DIR}/proc"
	mkdir -p "${proc}/4242" "${proc}/60"
	printf '%s\0' /x/python /x/bin/freehand >"${proc}/4242/cmdline"
	printf '%s\0' /x/python /x/bin/freehand -p review >"${proc}/60/cmdline"
	export HR_PROC="${proc}"
	HR_RUNNER_PID=60 run "${HOOK}" freehand on_session_start <<<'{"session":"inner","cwd":"/work/x"}'
	[ ! -s "${TTY}" ]
	run "${HOOK}" freehand on_session_start <<<'{"session":"outer","cwd":"/work/x"}'
	[ "$(reported_argv)" = "${RUN} freehand freehand --resume outer " ]
}
