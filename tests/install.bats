#!/usr/bin/env bats
# install.sh against a throwaway HOME with configs that already hold hooks.

setup() {
	INSTALL="${BATS_TEST_DIRNAME}/../install.sh"
	TEST_DIR=$(mktemp -d -t herdr-test.XXXXXX)
	export HOME="${TEST_DIR}" SHELL=/bin/bash
	mkdir -p "${HOME}/.claude" "${HOME}/.codex" "${HOME}/.cursor" "${HOME}/.gemini/config"
	cat >"${HOME}/.claude/settings.json" <<-'EOF'
		{"model": "opus", "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "other-stop"}]}]}}
	EOF
	cat >"${HOME}/.codex/hooks.json" <<-'EOF'
		{"hooks": {"PreToolUse": [{"matcher": "apply_patch", "hooks": [{"type": "command", "command": "freeze"}]}]}}
	EOF
	cat >"${HOME}/.cursor/hooks.json" <<-'EOF'
		{"version": 1, "hooks": {"stop": [{"command": "/old/herdr-7501.sh stop"}, {"command": "keep-me"}]}}
	EOF
	echo '{"lint": {"PostToolUse": []}}' >"${HOME}/.gemini/config/hooks.json"
	mkdir "${HOME}/.freehand"
	cat >"${HOME}/.freehand/config.json" <<-'EOF'
		{"model": "m", "hooks": {"pre_bash": "check", "on_session_start": {"command": "log", "timeout_s": 5}, "post_turn": ["notify"]}}
	EOF
	echo 'alias ll="ls -l"' >"${HOME}/.bashrc"
	for f in .claude/settings.json .codex/hooks.json .bashrc; do
		cp "${HOME}/${f}" "${HOME}/${f}.orig"
	done
}

teardown() {
	# Only ever remove the directory this test created.
	if [[ "${TEST_DIR:-}" == */herdr-test.* ]]; then
		rm -rf "${TEST_DIR}"
	fi
}

count_ours() {
	grep -o 'herdr-agent-hook' "$1" | wc -l | tr -d ' '
}

@test "install adds each hook once and keeps other hooks" {
	"${INSTALL}" >/dev/null
	"${INSTALL}" >/dev/null
	[ "$(count_ours "${HOME}/.claude/settings.json")" = 2 ]
	[ "$(count_ours "${HOME}/.codex/hooks.json")" = 2 ]
	[ "$(count_ours "${HOME}/.cursor/hooks.json")" = 6 ]
	[ "$(count_ours "${HOME}/.gemini/config/hooks.json")" = 2 ]
	[ "$(jq -r '.hooks.Stop[0].hooks[0].command' "${HOME}/.claude/settings.json")" = other-stop ]
	[ "$(jq -r .model "${HOME}/.claude/settings.json")" = opus ]
	[ "$(jq -r '.hooks.PreToolUse[0].matcher' "${HOME}/.codex/hooks.json")" = apply_patch ]
	jq -e '.lint' "${HOME}/.gemini/config/hooks.json" >/dev/null
	[ "$(grep -c '>>> herdr-agent-resume >>>' "${HOME}/.bashrc")" = 1 ]
}

@test "install replaces the old Cursor status hook but keeps others" {
	"${INSTALL}" >/dev/null
	run grep -c herdr-7501 "${HOME}/.cursor/hooks.json"
	[ "${output}" = 0 ]
	jq -e '.hooks.stop | map(.command) | index("keep-me")' "${HOME}/.cursor/hooks.json" >/dev/null
}

@test "freehand: hooks of every form are kept, ours come after them" {
	"${INSTALL}" >/dev/null
	"${INSTALL}" >/dev/null
	local config="${HOME}/.freehand/config.json"
	[ "$(count_ours "${config}")" = 2 ]
	[ "$(jq -c '[.model, .hooks.pre_bash, .hooks.on_session_start[0], .hooks.post_turn[0]]' "${config}")" \
		= '["m","check",{"command":"log","timeout_s":5},"notify"]' ]
	[[ "$(jq -r '.hooks.on_session_start[1]' "${config}")" == */bin/herdr-agent-hook\ freehand\ on_session_start ]]
	"${INSTALL}" --uninstall >/dev/null
	[ "$(jq -c .hooks "${config}")" \
		= '{"pre_bash":"check","on_session_start":[{"command":"log","timeout_s":5}],"post_turn":["notify"]}' ]
	# A config without hooks gets them, and has none again afterwards.
	echo '{"model": "m"}' >"${config}"
	"${INSTALL}" >/dev/null
	[ "$(count_ours "${config}")" = 2 ]
	"${INSTALL}" --uninstall >/dev/null
	[ "$(jq -c . "${config}")" = '{"model":"m"}' ]
}

@test "install backs up the files it changes" {
	"${INSTALL}" >/dev/null
	ls "${HOME}"/.claude/settings.json.bak-herdr-agent-resume-* >/dev/null
	ls "${HOME}"/.bashrc.bak-herdr-agent-resume-* >/dev/null
}

@test "uninstall restores the original content" {
	"${INSTALL}" >/dev/null
	"${INSTALL}" --uninstall >/dev/null
	for f in .claude/settings.json .codex/hooks.json; do
		diff <(jq -S . "${HOME}/${f}.orig") <(jq -S . "${HOME}/${f}")
	done
	cmp "${HOME}/.bashrc.orig" "${HOME}/.bashrc"
	[ "$(count_ours "${HOME}/.cursor/hooks.json")" = 0 ]
	run jq -e '.["herdr-agent-resume"]' "${HOME}/.gemini/config/hooks.json"
	[ "${status}" -ne 0 ]
}

@test "agents that are not installed are left alone" {
	rm -rf "${TEST_DIR}/.codex"
	"${INSTALL}" >/dev/null
	[ ! -e "${HOME}/.codex" ]
}

@test "the bashrc snippet starts agy as if over SSH only in herdr" {
	"${INSTALL}" >/dev/null
	mkdir -p "${HOME}/bin"
	printf '#!/bin/sh\necho "ssh=${SSH_CONNECTION:-none}"\n' >"${HOME}/bin/agy"
	chmod +x "${HOME}/bin/agy"
	run env -u SSH_CONNECTION PATH="${HOME}/bin:${PATH}" HC_TERMINAL_ID=t1 bash -c "source '${HOME}/.bashrc'; agy"
	[ "${output}" = "ssh=herdr" ]
	run env -u SSH_CONNECTION -u HC_TERMINAL_ID PATH="${HOME}/bin:${PATH}" bash -c "source '${HOME}/.bashrc'; agy"
	[ "${output}" = "ssh=none" ]
}

@test "the bashrc snippet starts Codex without its shared server only in herdr" {
	"${INSTALL}" >/dev/null
	mkdir -p "${HOME}/bin"
	printf '#!/bin/sh\necho "$*"\n' >"${HOME}/bin/codex"
	chmod +x "${HOME}/bin/codex"
	run env PATH="${HOME}/bin:${PATH}" HC_TERMINAL_ID=t1 bash -c "source '${HOME}/.bashrc'; codex resume 019a"
	[ "${output}" = "--no-daemon resume 019a" ]
	run env -u HC_TERMINAL_ID PATH="${HOME}/bin:${PATH}" bash -c "source '${HOME}/.bashrc'; codex resume 019a"
	[ "${output}" = "resume 019a" ]
}

@test "the bashrc block holds functions only for installed agents" {
	"${INSTALL}" >/dev/null
	rm -rf "${TEST_DIR}/.codex"
	"${INSTALL}" >/dev/null
	grep -q 'agy()' "${HOME}/.bashrc"
	run grep -c 'codex()' "${HOME}/.bashrc"
	[ "${output}" = 0 ]
	rm -rf "${TEST_DIR}/.gemini" "${TEST_DIR}/.cursor"
	"${INSTALL}" >/dev/null
	run grep -c 'herdr-agent-resume' "${HOME}/.bashrc"
	[ "${output}" = 0 ]
}

@test "the bashrc snippet starts Cursor through herdr-agent-run only in herdr" {
	"${INSTALL}" >/dev/null
	mkdir -p "${HOME}/bin"
	printf '#!/bin/sh\necho "$*"\n' >"${HOME}/bin/cursor-agent"
	chmod +x "${HOME}/bin/cursor-agent"
	: >"${HOME}/tty"
	run env PATH="${HOME}/bin:${PATH}" HC_TERMINAL_ID=t1 HR_TTY="${HOME}/tty" \
		bash -c "source '${HOME}/.bashrc'; cursor-agent --resume=c-7"
	[ "${output}" = "--resume=c-7" ]
	grep -q $'\e]7501;state=idle:app=cursor-agent' "${HOME}/tty"
	run env -u HC_TERMINAL_ID bash -c "source '${HOME}/.bashrc'; type -t cursor-agent"
	[ "${output}" != function ]
}

@test "agent is wrapped only when it is Cursor's" {
	mkdir -p "${HOME}/bin" "${HOME}/cursor-agent/v1" "${HOME}/other"
	printf '#!/bin/sh\n' >"${HOME}/cursor-agent/v1/cursor-agent"
	printf '#!/bin/sh\n' >"${HOME}/other/agent"
	chmod +x "${HOME}/cursor-agent/v1/cursor-agent" "${HOME}/other/agent"
	ln -s "${HOME}/cursor-agent/v1/cursor-agent" "${HOME}/bin/agent"
	jq_dir=$(dirname "$(command -v jq)")
	PATH="${HOME}/bin:${jq_dir}:/usr/bin:/bin" "${INSTALL}" >/dev/null
	grep -q '^  agent()' "${HOME}/.bashrc"
	PATH="${HOME}/other:${jq_dir}:/usr/bin:/bin" "${INSTALL}" >/dev/null
	run grep -c '^  agent()' "${HOME}/.bashrc"
	[ "${output}" = 0 ]
	grep -q '^  cursor-agent()' "${HOME}/.bashrc"
}

@test "zsh users get the functions in ~/.zshrc too, and uninstall removes them" {
	echo 'setopt autocd' >"${HOME}/.zshrc"
	cp "${HOME}/.zshrc" "${HOME}/.zshrc.orig"
	SHELL=/bin/zsh "${INSTALL}" >/dev/null
	[ "$(grep -c '>>> herdr-agent-resume >>>' "${HOME}/.zshrc")" = 1 ]
	[ "$(grep -c '>>> herdr-agent-resume >>>' "${HOME}/.bashrc")" = 1 ]
	SHELL=/bin/zsh "${INSTALL}" --uninstall >/dev/null
	cmp "${HOME}/.zshrc.orig" "${HOME}/.zshrc"
}

@test "no ~/.zshrc is created for bash users" {
	"${INSTALL}" >/dev/null
	[ ! -e "${HOME}/.zshrc" ]
}

@test "the zshrc snippet works in zsh" {
	command -v zsh >/dev/null || skip "no zsh here"
	SHELL=/bin/zsh "${INSTALL}" >/dev/null
	mkdir -p "${HOME}/bin"
	printf '#!/bin/sh\necho "$*"\n' >"${HOME}/bin/codex"
	chmod +x "${HOME}/bin/codex"
	run env PATH="${HOME}/bin:${PATH}" HC_TERMINAL_ID=t1 zsh -fc "source '${HOME}/.zshrc'; codex resume 019a"
	[ "${output}" = "--no-daemon resume 019a" ]
}
