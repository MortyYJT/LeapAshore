.PHONY: help dev build test verify install clean screenshots check-origins
.PHONY: api-install api-test api-dev api-dev-bg wait-api browser-test check-venv
.PHONY: db-up db-down migrate revision seed worker beat
.PHONY: check-dates check-roadmap-mirror

WEB := web
API_ORIGIN ?= http://127.0.0.1:8000

UV ?= $(if $(wildcard $(CURDIR)/.runtime-tools/uv-aarch64-apple-darwin/uv),$(CURDIR)/.runtime-tools/uv-aarch64-apple-darwin/uv,uv)
export UV_CACHE_DIR := $(CURDIR)/.runtime-tools/uv-cache

help:  ## List documented targets
	@grep -E '^[a-z][a-z0-9-]*:.*##[[:space:]]+[^[:space:]]' $(MAKEFILE_LIST) \
	  | sed 's/:.*##[[:space:]]*/\t/' | sort | awk -F'\t' '{printf "  %-24s %s\n", $$1, $$2}'

install: api-install  ## Install frontend and backend dependencies
	cd $(WEB) && npm ci --no-audit --no-fund --cache ../.npm-cache

dev: db-up api-dev-bg  ## Start the database, the API on :8000 and the frontend dev server on :3000
	@trap 'kill 0' EXIT INT TERM; cd $(WEB) && npm run dev

api-dev-bg:  ## Start the API in the background and wait until it answers
	@cd api && AUTH_ENABLED=$${AUTH_ENABLED:-true} nohup .venv/bin/uvicorn app.main:app --port 8000 >/tmp/leapashore-api.log 2>&1 &
	@$(MAKE) --no-print-directory wait-api

build:  ## Type-check and build into .next-build so a running dev server is untouched
	cd $(WEB) && NEXT_DIST_DIR=.next-build npm run build

test: check-dates check-roadmap-mirror api-test  ## Run the frontend type-check and unit tests, plus the backend tests
	cd $(WEB) && npm test
	api/.venv/bin/python -m pytest -q -p no:cacheprovider deploy/cd/tests

verify: test  ## Run Web, backend and deployment checks and a production Web build with the full isolated browser walkthrough
	api/.venv/bin/python -IB api/tests/clients.py full

browser-test: check-venv  ## Build the Web app and exercise the critical account and application flows
	api/.venv/bin/python -IB api/tests/clients.py smoke

screenshots: check-venv  ## Run the full isolated walkthrough and save screenshots under docs/screenshots/
	api/.venv/bin/python -IB api/tests/clients.py screenshots

wait-api:  ## Wait for the API started by api-dev-bg to answer
	@for i in $$(seq 1 40); do \
	  curl -fsS -o /dev/null --max-time 2 "$(API_ORIGIN)/api/health" && break; \
	  test $$i -lt 40 || { echo "后端 20 秒内未启动，见 /tmp/leapashore-api.log" >&2; exit 1; }; \
	  sleep 0.5; \
	done

check-dates:  ## Fail if a verification date is hardcoded in source or seed data
	node scripts/check-no-fake-dates.cjs


check-roadmap-mirror:  ## Fail if the seeded roadmap stops mirroring web/lib/roadmap.ts
	node scripts/verify-roadmap-mirror.cjs

check-origins:  ## Assert the dev server is interactive from every allowed origin (needs make dev running)
	node scripts/dev-origin-check.cjs

clean:  ## Remove build output
	rm -rf $(WEB)/.next $(WEB)/.next-build $(WEB)/node_modules
	@echo "Cleaned. Run make install again to restore node_modules."

api-install:  ## Create the backend venv (if missing) and install the backend dependencies
	@command -v "$(UV)" >/dev/null || { echo "Install uv or set UV to the binary path." >&2; exit 1; }
	@test -x api/.venv/bin/python || "$(UV)" venv --python 3.12 api/.venv
	cd api && "$(UV)" pip install --python .venv/bin/python -e ".[test]"

check-venv:  ## Fail unless the backend virtualenv exists
	@test -x api/.venv/bin/python || { echo "api/.venv is missing; run make api-install first" >&2; exit 1; }

api-test: check-venv  ## Run the backend tests in the project-local venv
	cd api && PYTEST_ADDOPTS= .venv/bin/python -B -m pytest -q -p no:cacheprovider

api-dev:  ## Start the backend dev server on :8000
	cd api && .venv/bin/uvicorn app.main:app --reload --port 8000

# The collection queue (openspec/changes/archive/2026-10-30-collect-queue) from the venv, where Chrome can render pages.
worker:  ## Run a collection-queue worker (Celery) against the local Redis and database
	cd api && .venv/bin/celery -A app.worker worker --pool threads --concurrency 4 --loglevel INFO

beat:  ## Run the collection-queue beat (daily re-collection, cleanup in login mode)
	cd api && .venv/bin/celery -A app.worker beat --loglevel INFO --schedule var/celerybeat-schedule

db-up:  ## Start the database and Redis containers
	docker compose up -d db redis

db-down:  ## Stop the database container
	docker compose down

migrate:  ## Apply the database migrations
	cd api && .venv/bin/alembic upgrade head

revision:  ## Generate a new migration, usage: make revision m="add profiles"
	cd api && .venv/bin/alembic revision --autogenerate -m "$(m)"

seed:  ## Seed the placeholder program catalogue
	cd api && .venv/bin/python seed_cli.py

.PHONY: mac-deps mac-build mac-test mac-install mac-dmg mac-verify-dmg mac-install-dmg
mac-deps:
	cd shared && npm ci --no-fund --no-audit

mac-build: mac-deps  ## Build the native application from this checkout
	bash macos/LeapAshore/Tools/desktop.sh build

mac-test: check-venv mac-deps  ## Verify native windows and API integration without installing the app
	bash macos/LeapAshore/Tools/desktop.sh test

mac-install: mac-deps  ## Replace only the official application on the Desktop
	bash macos/LeapAshore/Tools/desktop.sh install

mac-dmg: mac-build  ## Package and mount-check a native drag-install disk image
	bash macos/LeapAshore/Tools/disk-image.sh create

mac-verify-dmg:  ## Verify the supplied DMG and SHA256 without installing
	bash macos/LeapAshore/Tools/disk-image.sh verify

mac-install-dmg:  ## Install the supplied DMG at this revision after checking SHA256
	bash macos/LeapAshore/Tools/disk-image.sh install
