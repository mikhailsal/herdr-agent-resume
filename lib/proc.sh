# shellcheck shell=bash
# Process helpers: find the agent process that owns this hook, its terminal,
# and the flags it was started with.

hr_parent_of() {
	ps -o ppid= -p "$1" 2>/dev/null | tr -d ' '
}

hr_comm_of() {
	ps -o comm= -p "$1" 2>/dev/null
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

# The terminal device of a process, e.g. /dev/pts/7. Hooks run without a
# controlling terminal, so /dev/tty does not work for them.
hr_tty_of() {
	if [[ -n "${HR_TTY:-}" ]]; then
		echo "${HR_TTY}"
		return 0
	fi
	local tty
	tty=$(ps -o tty= -p "$1" 2>/dev/null | tr -d ' ')
	[[ -n "${tty}" && "${tty}" != "?" ]] || return 1
	echo "/dev/${tty}"
}

# Print a process's argv, one NUL-terminated argument each.
hr_cmdline_of() {
	if [[ -n "${HR_CMDLINE:-}" ]]; then
		printf '%s' "${HR_CMDLINE}" | tr '\n' '\0'
		return 0
	fi
	cat "/proc/$1/cmdline" 2>/dev/null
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
