SHELL := /bin/bash

# Tunables (override on the command line, e.g. `make sitemap SITEMAP=... N=50`)
N ?= 100
C ?= 10
TIMEOUT ?= 30
LIMIT ?= 20
URLS ?=
FILE ?= urls.txt
SITEMAP ?=
OUT ?=
EXTRA_AB_ARGS ?=

RUN = docker compose run --rm \
	-e N=$(N) -e C=$(C) -e TIMEOUT=$(TIMEOUT) -e LIMIT=$(LIMIT) \
	-e EXTRA_AB_ARGS="$(EXTRA_AB_ARGS)" \
	$(if $(OUT),-e OUT=results/$(OUT)) \
	$(if $(URLS),-e URLS="$(URLS)") \
	$(if $(FILE),-e FILE=$(FILE)) \
	$(if $(SITEMAP),-e SITEMAP=$(SITEMAP)) \
	ab scripts/run.sh

.PHONY: help build urls file sitemap bench clean

help:
	@echo "Targets:"
	@echo "  make build                         - build the ab benchmark image"
	@echo "  make urls URLS=\"https://a https://b\" [N=100 C=10]"
	@echo "  make file [FILE=urls.txt] [N=100 C=10]"
	@echo "  make sitemap SITEMAP=https://site/sitemap.xml [LIMIT=20 N=100 C=10]"
	@echo "  make bench [URLS=...] [FILE=...] [SITEMAP=...]   - combine sources"
	@echo "  make clean                         - remove saved CSV results"
	@echo ""
	@echo "Results are appended as CSV under results/ (one file per run,"
	@echo "timestamped unless OUT=<name>.csv is given)."

build:
	docker compose build

# Target-specific variable overrides (not shell env — these rebind the make
# variables used inside $(RUN) before it gets expanded for this target only).
urls: FILE :=
urls: build
	$(if $(URLS),,$(error Set URLS="https://... https://..."))
	$(RUN)

file: build
	$(RUN)

sitemap: FILE :=
sitemap: build
	$(if $(SITEMAP),,$(error Set SITEMAP=https://your-site/sitemap.xml))
	$(RUN)

# Runs with whatever combination of URLS / FILE / SITEMAP was set on the CLI.
bench: build
	$(RUN)

clean:
	rm -f results/*.csv
