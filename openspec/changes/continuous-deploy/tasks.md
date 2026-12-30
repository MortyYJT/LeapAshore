## Progress checklist

Implementation merged in [#130](https://github.com/MortyYJT/LeapAshore/pull/130). The [main CI](https://github.com/MortyYJT/LeapAshore/actions/runs/52770952442) and [automatic Web deployment](https://github.com/MortyYJT/LeapAshore/actions/runs/52772495119) on 2026-12-30 demonstrate the server and GitHub integration. No secrets are recorded here.

- [x] 1.1 `deploy/cd/leapashore-cd.sh`: status / deploy / result, backup, quiet wait, health, rollback, prune, detached run (tests: `deploy/cd/tests/test_server.py`)
- [x] 1.2 `deploy/cd/plan.py`: services from the diff, config drift check (tests: `test_plan.py`)
- [x] 1.3 `deploy/cd/remote.sh`: retries, follow a dropped deploy (tests: `test_remote.py`)
- [x] 1.4 `.github/workflows/deploy.yml`; CI job `deploy-scripts` (shellcheck + tests); `make test` runs the tests
- [x] 1.5 `docs/deploy.md` "Continuous deployment"
- [x] 2.1 Server setup. The [remote client](../../../deploy/cd/remote.sh) successfully used the configured status and deployment commands. The [operations guide](../../../docs/deploy.md#continuous-deployment) documents the forced-command key, `~/bin/leapashore-cd` and `.cd-deployed`. This is operational evidence only, without a separate audit of the key restrictions.
- [x] 2.2 GitHub: `PROD_SSH_KEY`, `PROD_KNOWN_HOSTS` secrets, `PROD_SSH_TARGET` variable
- [ ] 2.3 Locate receipts for the original no-op merge run and manual Web deployment. Check simulated rollback separately in [the deployment tests](../../../deploy/cd/tests/). A later successful automatic deploy cannot establish these steps. Do not induce a production failure.
