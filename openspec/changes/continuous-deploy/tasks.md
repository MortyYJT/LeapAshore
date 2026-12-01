## Progress checklist

Branch `claude/cd`.

- [x] 1.1 `deploy/cd/leapashore-cd.sh`: status / deploy / result, backup, quiet wait, health, rollback, prune, detached run (tests: `deploy/cd/tests/test_server.py`)
- [x] 1.2 `deploy/cd/plan.py`: services from the diff, config drift check (tests: `test_plan.py`)
- [x] 1.3 `deploy/cd/remote.sh`: retries, follow a dropped deploy (tests: `test_remote.py`)
- [x] 1.4 `.github/workflows/deploy.yml`; CI job `deploy-scripts` (shellcheck + tests); `make test` runs the tests
- [x] 1.5 `docs/deploy.md` "Continuous deployment"
- [ ] 2.1 Server: install `~/bin/leapashore-cd`, the forced-command key, `.cd-deployed`
- [ ] 2.2 GitHub: `PROD_SSH_KEY`, `PROD_KNOWN_HOSTS` secrets, `PROD_SSH_TARGET` variable
- [ ] 2.3 First run on the merge commit (expect: nothing to deploy), then a web deploy by hand, then a deploy that rolls back is not tried in production (covered by tests)
