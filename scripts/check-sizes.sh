#!/usr/bin/env bash
# Enforce size limits: source files <= 500 lines, test files <= 1000 lines,
# shell functions <= 80 lines. Exceptions live in scripts/size-allowlist.txt as
# "<path> <max-lines>" or "<path>:<function> <max-lines>"; an exception may
# shrink, never grow.
set -euo pipefail

cd "$(dirname "$0")/.."

readonly SOURCE_LIMIT=500
readonly TEST_LIMIT=1000
readonly FUNCTION_LIMIT=80
readonly ALLOWLIST=scripts/size-allowlist.txt

failed=0

allowed() {
	local key=$1
	[[ -f "${ALLOWLIST}" ]] || return 1
	awk -v k="${key}" '$1 == k { print $2; found = 1 } END { exit !found }' "${ALLOWLIST}"
}

check_file() {
	local file=$1 limit=$2 lines max
	lines=$(wc -l <"${file}")
	if max=$(allowed "${file}"); then
		limit=${max}
	fi
	if [[ "${lines}" -gt "${limit}" ]]; then
		echo "too long: ${file} has ${lines} lines (limit ${limit})" >&2
		failed=1
	fi
}

# Shell functions are written shfmt-style: "name() {" ... "}" at the same indent.
check_functions() {
	local file=$1 name lines limit max
	while read -r name lines; do
		limit=${FUNCTION_LIMIT}
		if max=$(allowed "${file}:${name}"); then
			limit=${max}
		fi
		if [[ "${lines}" -gt "${limit}" ]]; then
			echo "function too long: ${file}:${name} has ${lines} lines (limit ${limit})" >&2
			failed=1
		fi
	done < <(awk '
		match($0, /^[ \t]*([A-Za-z_][A-Za-z0-9_]*)\(\)[ \t]*\{[ \t]*$/) {
			indent = $0; sub(/[^ \t].*/, "", indent)
			name = $0; sub(/^[ \t]*/, "", name); sub(/\(\).*/, "", name)
			start = NR; open = 1; next
		}
		open && $0 == indent "}" { print name, NR - start + 1; open = 0 }
	' "${file}")
}

while IFS= read -r file; do
	case "${file}" in
		tests/*) check_file "${file}" "${TEST_LIMIT}" ;;
		*) check_file "${file}" "${SOURCE_LIMIT}" ;;
	esac
	case "${file}" in
		*.sh | *.bash | *.bats | bin/*) check_functions "${file}" ;;
		*) ;;
	esac
done < <(git ls-files --cached --others --exclude-standard -- ':!*.md' ':!LICENSE' ':!scripts/size-allowlist.txt')

if [[ "${failed}" -ne 0 ]]; then
	exit 1
fi
echo "sizes ok"
