# shellcheck shell=bash
# Process helpers: find the agent process that owns this hook, its terminal,
# and the flags it was started with.
#
# On Linux they read /proc: that starts no process, while one ps takes 70 ms
# or more on a machine with many processes, and a hook asks a dozen times.
# macOS has no /proc, so there they ask ps.

HR_PROC=${HR_PROC:-/proc}

# hr_proc_stat PID: the fields of /proc/PID/stat after the process name (which
# may hold spaces and parentheses), from the state on: state ppid pgrp
# session tty_nr ...
hr_proc_stat() {
	local stat
	IFS= read -r stat 2>/dev/null <"${HR_PROC}/$1/stat" || return 1
	echo "${stat##*) }"
}

hr_parent_of() {
	local stat ppid
	if stat=$(hr_proc_stat "$1"); then
		read -r _ ppid _ <<<"${stat}"
		echo "${ppid}"
		return 0
	fi
	ps -o ppid= -p "$1" 2>/dev/null | tr -d ' '
}

# The process's name. macOS ps prints the full path of the program here.
hr_comm_of() {
	local comm
	if ! IFS= read -r comm 2>/dev/null <"${HR_PROC}/$1/comm"; then
		comm=$(ps -o comm= -p "$1" 2>/dev/null) || return 1
	fi
	echo "${comm##*/}"
}

hr_is_shell() {
	case "$(hr_comm_of "$1")" in
		bash | zsh | sh | dash | fish | nu | ksh | -bash | -zsh) return 0 ;;
		*) return 1 ;;
	esac
}

# The agent process that started this hook: the child of the terminal's root
# shell on the way up from this process. If the agent itself is the terminal's
# root (herdr restarted it directly), that is the root. The root is the process
# whose parent is herdr-core's holder.
hr_owner_pid() {
	if [[ -n "${HR_OWNER_PID:-}" ]]; then
		echo "${HR_OWNER_PID}"
		return 0
	fi
	local pid=$$ parent below=""
	while [[ "${pid:-0}" -gt 1 ]]; do
		parent=$(hr_parent_of "${pid}")
		[[ -n "${parent}" ]] || return 1
		if [[ "$(hr_comm_of "${parent}")" == herdr-core ]]; then
			if [[ -n "${below}" ]] && hr_is_shell "${pid}"; then
				echo "${below}"
			else
				echo "${pid}"
			fi
			return 0
		fi
		below=${pid}
		pid=${parent}
	done
	return 1
}

# hr_root_pid PID: the process herdr-core started in PID's terminal, normally
# its shell: the one on the way up from PID whose parent is herdr-core.
hr_root_pid() {
	local pid=$1 parent
	while [[ "${pid:-0}" -gt 1 ]]; do
		parent=$(hr_parent_of "${pid}")
		[[ -n "${parent}" ]] || return 1
		if [[ "$(hr_comm_of "${parent}")" == herdr-core ]]; then
			echo "${pid}"
			return 0
		fi
		pid=${parent}
	done
	return 1
}

# The process that ran this hook: the nearest one above it that is no shell.
hr_runner_pid() {
	if [[ -n "${HR_RUNNER_PID:-}" ]]; then
		echo "${HR_RUNNER_PID}"
		return 0
	fi
	local pid
	pid=$(hr_parent_of $$)
	while [[ "${pid:-0}" -gt 1 ]]; do
		if ! hr_is_shell "${pid}"; then
			echo "${pid}"
			return 0
		fi
		pid=$(hr_parent_of "${pid}")
	done
	return 1
}

# hr_is_nested OWNER PROGRAM: whether the agent that ran this hook was started
# by another one in the same terminal, as when Codex runs "codex exec". That is
# so if above it, up to OWNER, a process's program matches the regex PROGRAM.
# What merely starts an agent (timeout, node with codex.js) does not match.
hr_is_nested() {
	local pid program
	pid=$(hr_runner_pid) || return 1
	while [[ "${pid:-0}" -gt 1 && "${pid}" != "$1" ]]; do
		pid=$(hr_parent_of "${pid}")
		program=""
		IFS= read -r -d '' program < <(hr_cmdline_of "${pid}") || true
		if [[ "${program}" =~ $2 ]]; then
			return 0
		fi
	done
	return 1
}

# hr_environ_of PID NAME: a variable PID was started with. Only from /proc:
# without it (macOS) there is no answer.
hr_environ_of() {
	local entry
	while IFS= read -r -d '' entry; do
		if [[ "${entry}" == "$2="* ]]; then
			echo "${entry#*=}"
			return 0
		fi
	done 2>/dev/null <"${HR_PROC}/$1/environ"
	return 1
}

# The terminal device of a process, e.g. /dev/pts/7. Hooks run without a
# controlling terminal, so /dev/tty does not work for them.
hr_tty_of() {
	if [[ -n "${HR_TTY:-}" ]]; then
		echo "${HR_TTY}"
		return 0
	fi
	local tty
	tty=$(hr_proc_tty "$1") || tty=$(ps -o tty= -p "$1" 2>/dev/null | tr -d ' ')
	# No terminal: "?" on Linux, "??" on macOS.
	[[ -n "${tty}" && "${tty}" != \?* ]] || return 1
	echo "/dev/${tty}"
}

# hr_proc_tty PID: the process's pseudo-terminal from /proc, e.g. pts/7. The
# stat file gives it as a device number; pts devices have majors 136 to 143.
hr_proc_tty() {
	local stat tty_nr major minor
	stat=$(hr_proc_stat "$1") || return 1
	read -r _ _ _ _ tty_nr _ <<<"${stat}"
	major=$(((tty_nr >> 8) & 0xfff))
	minor=$(((tty_nr & 0xff) | ((tty_nr >> 12) & 0xfff00)))
	((major >= 136 && major <= 143)) || return 1
	echo "pts/$(((major - 136) * 256 + minor))"
}

# Print a process's argv, one NUL-terminated argument each.
hr_cmdline_of() {
	if [[ -n "${HR_CMDLINE:-}" ]]; then
		printf '%s' "${HR_CMDLINE}" | tr '\n' '\0'
		return 0
	fi
	if [[ -r "${HR_PROC}/$1/cmdline" ]]; then
		cat "${HR_PROC}/$1/cmdline" 2>/dev/null
	else
		hr_cmdline_from_ps "$1"
	fi
}

# Without /proc (macOS) ps gives the arguments joined by spaces, so an
# argument that contains a space comes back split. IFS is set because bash 3.2
# passes the one of "IFS= read ... < <(hr_cmdline_of PID)" on to here.
hr_cmdline_from_ps() {
	local line IFS=$' \t\n'
	local -a args=()
	line=$(ps -ww -o args= -p "$1" 2>/dev/null) || return 1
	read -r -a args <<<"${line}"
	[[ ${#args[@]} -gt 0 ]] || return 1
	printf '%s\0' "${args[@]}"
}

# hr_keep_flags "<spec>" ARG... prints the arguments listed in spec, each
# NUL-terminated. spec is a space-separated list of "flag:arity", arity 0 for
# switches and 1 for flags that take a value ("--model x" or "--model=x").
# Everything else (prompts, session ids, the program path) is dropped.
hr_keep_flags() {
	local spec=" $1 " arg name i=0
	shift
	local -a args=("$@")
	while [[ ${i} -lt ${#args[@]} ]]; do
		arg=${args[i]}
		name=${arg%%=*}
		if [[ "${spec}" == *" ${name}:0 "* && "${arg}" == "${name}" ]]; then
			printf '%s\0' "${arg}"
		elif [[ "${spec}" == *" ${name}:1 "* ]]; then
			if [[ "${arg}" == *=* ]]; then
				printf '%s\0' "${arg}"
			elif [[ $((i + 1)) -lt ${#args[@]} ]]; then
				printf '%s\0%s\0' "${arg}" "${args[i + 1]}"
				i=$((i + 1))
			fi
		fi
		i=$((i + 1))
	done
}
