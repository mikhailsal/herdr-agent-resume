#!/usr/bin/env bats
# The OSC 7577 report must match herdr-core's own published test vectors
# (crates/herdr-core/src/resume/protocol.rs).

setup() {
	HR_ROOT=$(cd "${BATS_TEST_DIRNAME}/.." && pwd)
	export HR_ROOT
	# shellcheck source=lib/herdr.sh
	source "${HR_ROOT}/lib/herdr.sh"
	export OSC7577_TOKEN=dummy-token-replace-me
	TEST_DIR=$(mktemp -d -t herdr-test.XXXXXX)
}

teardown() {
	# Only ever remove the directory this test created.
	if [[ "${TEST_DIR:-}" == */herdr-test.* ]]; then
		rm -rf "${TEST_DIR}"
	fi
}

@test "mac matches the published clear report" {
	run hr_mac "pid=74877:time=1795543200:clear=1" "${OSC7577_TOKEN}"
	[ "${output}" = c30603369f98fef581a4098be889175b0c74f0641e49f8b25f4326cb38f97c93 ]
}

@test "without sha256sum (macOS) the mac comes from shasum" {
	command -v shasum >/dev/null || skip "no shasum here"
	mkdir "${TEST_DIR}/bin"
	ln -s "$(command -v shasum)" "${TEST_DIR}/bin/shasum"
	PATH="${TEST_DIR}/bin" run hr_mac "pid=74877:time=1795543200:clear=1" "${OSC7577_TOKEN}"
	[ "${output}" = c30603369f98fef581a4098be889175b0c74f0641e49f8b25f4326cb38f97c93 ]
}

@test "a long argument is encoded on one line" {
	body=$(hr_resume_body 1 2 "" "$(printf 'x%.0s' {1..200})")
	[ "$(printf '%s' "${body}" | wc -l | tr -d ' ')" = 0 ]
	[ "$(printf '%s' "${body#*argv=}" | base64 --decode | wc -c | tr -d ' ')" = 200 ]
}

@test "body and mac match the published nvim report" {
	body=$(hr_resume_body 74877 1795543200 "" nvim -S /home/user/.local/state/nvim/sessions/8f2c1d.vim)
	[ "${body}" = "pid=74877:time=1795543200:argv=bnZpbQ==,LVM=,L2hvbWUvdXNlci8ubG9jYWwvc3RhdGUvbnZpbS9zZXNzaW9ucy84ZjJjMWQudmlt" ]
	[ "$(hr_mac "${body}" "${OSC7577_TOKEN}")" = 9dbb99bfb856749a87563839d7ce9062818d78cf25909db93f309e0cd3b1909b ]
}

@test "body and mac match the published report with a cwd" {
	body=$(hr_resume_body 74877 1795543200 /home/user/src/project lazygit)
	[ "${body}" = "pid=74877:time=1795543200:argv=bGF6eWdpdA==:cwd=L2hvbWUvdXNlci9zcmMvcHJvamVjdA==" ]
	[ "$(hr_mac "${body}" "${OSC7577_TOKEN}")" = 35cb909805c380336efd3689a125acc774a9dec8422a1d21492ebec06ca758e1 ]
}

@test "the report is one OSC 7577 sequence ending in ST" {
	tty="${TEST_DIR}/tty"
	: >"${tty}"
	HR_OWNER_PID=4242 HR_TTY="${tty}" hr_report_resume /tmp claude --resume abc
	run cat "${tty}"
	[[ "${output}" == $'\e]7577;pid=4242:time='*':argv='*':cwd=L3RtcA==:mac='*$'\e\\' ]]
}

@test "no report without a token" {
	tty="${TEST_DIR}/tty"
	: >"${tty}"
	# An empty /proc: these tests may run in a herdr terminal with a real token.
	HR_PROC="${TEST_DIR}" OSC7577_TOKEN="" HR_OWNER_PID=4242 HR_TTY="${tty}" hr_report_resume /tmp claude
	[ ! -s "${tty}" ]
}

@test "status is an OSC 7501 sequence" {
	tty="${TEST_DIR}/tty"
	: >"${tty}"
	HR_OWNER_PID=4242 HR_TTY="${tty}" hr_report_status working cursor-agent
	[ "$(cat "${tty}")" = $'\e]7501;state=working:app=cursor-agent\e\\' ]
}

keep() {
	hr_keep_flags "$@" | tr '\0' ' '
}

@test "keep_flags keeps listed switches and flags with values" {
	run keep "--yolo:0 -m:1 --model:1" node /x/codex.js --yolo -m gpt --model=o3 "fix it"
	[ "${output}" = "--yolo -m gpt --model=o3 " ]
}

@test "keep_flags drops prompts, session ids and unknown flags" {
	run keep "--model:1" claude --resume abc --print "hello" --model
	[ "${output}" = "" ]
}

@test "keep_flags does not take a value for a switch" {
	run keep "--force:0" cursor-agent --force=1 --force
	[ "${output}" = "--force " ]
}
