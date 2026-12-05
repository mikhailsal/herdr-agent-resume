#!/usr/bin/env bash
# Every check CI and the pre-push hook run: lint, format, size limits, tests.
set -euo pipefail

cd "$(dirname "$0")/.."

mapfile -t shell_files < <(git ls-files --cached --others --exclude-standard -- '*.sh' '*.bash' 'bin/*' '.githooks/*')

echo "== shellcheck"
shellcheck --severity=style --enable=all "${shell_files[@]}"

echo "== shfmt"
shfmt --diff "${shell_files[@]}" tests/*.bats

echo "== sizes"
scripts/check-sizes.sh

echo "== tests"
bats tests

echo "all checks passed"
