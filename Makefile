# Common operations. docs/building.md has the details behind each one.
#   make build              # the development app, debug, into build/Manija.app
#   make build CONFIG=release
#   make build.dev          # the same as make build CONFIG=debug
#   make build.release      # the same as make build CONFIG=release; it publishes nothing
#   make run                # build it, then open it
#   make run.dev            # the same as make run CONFIG=debug
#   make run.release        # the same as make run CONFIG=release

CONFIG ?= debug
APP := build/Manija.app

.PHONY: build build.dev build.release run run.dev run.release

build:
	scripts/build-app.sh $(CONFIG)

build.dev:
	$(MAKE) build CONFIG=debug

build.release:
	$(MAKE) build CONFIG=release

run: build
	open $(APP)

run.dev:
	$(MAKE) run CONFIG=debug

run.release:
	$(MAKE) run CONFIG=release
