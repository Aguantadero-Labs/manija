# Common operations. docs/building.md has the details behind each one.
# Each target's "##" comment is what make help prints for it.

CONFIG ?= debug
APP := build/Manija.app

.PHONY: build build.dev build.release run run.dev run.release help

build: ## Build the development app into build/Manija.app (CONFIG=debug or release, default debug)
	scripts/build-app.sh $(CONFIG)

build.dev: ## Build it, debug
	$(MAKE) build CONFIG=debug

build.release: ## Build it, optimized; it publishes nothing
	$(MAKE) build CONFIG=release

run: build ## Build it, then open it (CONFIG as for build)
	open $(APP)

run.dev: ## Build it, debug, then open it
	$(MAKE) run CONFIG=debug

run.release: ## Build it, optimized, then open it
	$(MAKE) run CONFIG=release

help: ## List these targets
	@awk 'BEGIN { FS = ":.*## " } /^[a-zA-Z0-9_.-]+:.*## / { printf "  %-15s %s\n", $$1, $$2 }' $(MAKEFILE_LIST)
