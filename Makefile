.PHONY: check hooks install uninstall

# Lint, format, size limits and tests (the same checks CI runs).
check:
	scripts/check.sh

# Run `make check` before every push.
hooks:
	git config core.hooksPath .githooks

# Wire the hooks into Claude Code, Codex, Cursor CLI and Antigravity CLI.
install:
	./install.sh

uninstall:
	./install.sh --uninstall
