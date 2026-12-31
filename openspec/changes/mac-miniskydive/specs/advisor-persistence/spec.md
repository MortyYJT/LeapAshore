## MODIFIED Requirements

### Requirement: Conversations belong to their subject

A conversation SHALL be reachable only by the subject that started it, and SHALL be deleted with it.
Signed-in conversations SHALL remain available until deletion. The server SHALL prevent deleting
the conversation of an accepted delegation until the original Mac reports a final outcome.

#### Scenario: Another subject answers someone's change

- **WHEN** a different subject sends a confirm with the same conversation id
- **THEN** nothing is pending for it, nothing is written, and the owner can still confirm

#### Scenario: Account deletion

- **WHEN** a subject is deleted
- **THEN** its conversations are deleted in the same transaction, and no other subject's

#### Scenario: Anonymous data merged at first login

- **WHEN** an anonymous subject is merged into an account
- **THEN** its conversations move to the account, except a conversation id the account already has

#### Scenario: Idle conversations

- **WHEN** a conversation has not been used for 90 days
- **THEN** the daily sweep deletes unclaimed anonymous conversations and retains those of registered accounts

#### Scenario: Pending result

- **WHEN** a delete includes a conversation with at least one accepted, unreported task
- **THEN** the entire deletion is refused, including after a service restart
