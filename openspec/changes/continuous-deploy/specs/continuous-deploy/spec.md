## ADDED Requirements

### Requirement: A commit on main that passed CI is deployed without building on the server

The system SHALL build the images of a `main` commit that passed CI on GitHub's machines, push them to
GHCR, and switch production to them, building only the images whose directory changed since the
deployed commit. The production server SHALL NOT build images during a deploy.

#### Scenario: Only the web changed

- **WHEN** a commit that changes only files under `web/` passes CI on `main`
- **THEN** only the web image is built and only the web container is replaced, and no database backup
  is taken

#### Scenario: Documentation only

- **WHEN** a commit changes neither `api/` nor `web/`
- **THEN** nothing is built and nothing on the server changes

### Requirement: A deploy that is not healthy is rolled back

The deploy SHALL keep the running images under a rollback tag before switching, check the site through
Caddy after switching, and on failure SHALL switch back to the kept images and fail the workflow.

#### Scenario: The new web image does not answer

- **WHEN** the health check fails after the switch
- **THEN** every replaced container runs its previous image again, the deployed commit stays the old
  one, and the workflow run fails

### Requirement: The api is backed up before it is replaced

A deploy that replaces the api SHALL first write a database dump and check it is complete, and SHALL
stop without changing any container when it is not.

#### Scenario: A cut-short dump

- **WHEN** the dump does not end with PostgreSQL's completion marker
- **THEN** no container is replaced and the partial file is removed

### Requirement: The deploy key can only deploy

The SSH key used by the workflow SHALL be accepted only as a forced command that understands `status`,
`deploy <sha> <services>` and `result <sha>`, and SHALL refuse any other command before running
docker. The registry token SHALL travel on stdin, never in a command line.

#### Scenario: Another command

- **WHEN** the key is used with any other command
- **THEN** the script exits with an error and runs no docker command

### Requirement: Server configuration is never overwritten

The workflow SHALL stop before building when the server's compose file or Caddyfile differs from the
commit's.

#### Scenario: A site block added on the server

- **WHEN** the server's Caddyfile has a block the commit's does not
- **THEN** the workflow fails with a message to sync `deploy/` by hand, and nothing is deployed
