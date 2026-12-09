# Convenience targets; install.sh / uninstall.sh do the real work.
PREFIX ?= $(HOME)/.local
SCRIPTS = bin/with-wine-cwd-fix bin/wine-cwd-fix-desktop libexec/wine-cwd-fix/wine \
          install.sh uninstall.sh tests/*.sh tests/fixtures/wine tests/fixtures/fake-daw \
          tests/fixtures/fake-real-wine/wine tests/fixtures/fake-real-wine/wineserver tools/release.sh

.PHONY: install install-dry-run uninstall lint test smoke real-wine check containers rename-repo release-check release-values

install:
	./install.sh --prefix "$(PREFIX)"
install-dry-run:
	./install.sh --prefix "$(PREFIX)" --dry-run
uninstall:
	./uninstall.sh --prefix "$(PREFIX)"
lint:
	@command -v shellcheck >/dev/null 2>&1 || { echo "lint: shellcheck is not installed (required)"; exit 1; }
	shellcheck --shell=sh --severity=style $(SCRIPTS)
test:
	sh tests/run.sh
smoke:
	sh tests/smoke-quickstart.sh
real-wine:
	sh tests/real-wine.sh
check: lint test smoke
containers:
	sh tests/containers.sh

# Release placeholders (article link in README.md, copyright holder in
# LICENSE): release-check fails while either is left; fill both in with
#   make release-values ARTICLE_URL=https://... COPYRIGHT_HOLDER='Name'
release-check:
	sh tools/release.sh check
release-values:
	sh tools/release.sh set $(if $(ARTICLE_URL),"ARTICLE_URL=$(ARTICLE_URL)") $(if $(COPYRIGHT_HOLDER),"COPYRIGHT_HOLDER=$(COPYRIGHT_HOLDER)")

# Move the repo to another GitHub home: make rename-repo NEW=owner/name
rename-repo:
	@test -n "$(NEW)" || { echo "usage: make rename-repo NEW=owner/name"; exit 2; }
	@old=$$(cat REPO_SLUG); \
	git grep -l -F "$$old" -- . ':!CHANGELOG.md' | xargs sed -i "s#$$old#$(NEW)#g"; \
	echo "$(NEW)" > REPO_SLUG; echo "renamed $$old -> $(NEW)"
