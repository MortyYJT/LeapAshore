## ADDED Requirements

### Requirement: Native control needs local authority

The native Mac client SHALL start an independent task only from explicit user input or
an authorized proposal for the current Mac. It SHALL keep the selected window, scope,
person and current task bound throughout execution.

#### Scenario: Independent launch

- **WHEN** the user opens a new sidebar task
- **THEN** the panel starts with an empty goal and no prior advisor context
- **AND** dictation produces an editable draft without dispatching it

#### Scenario: Local review

- **WHEN** a user limits a task to viewing or the system is checking an interrupted action
- **THEN** the host rejects any requested change even if the model asks for it

#### Scenario: Result is unknown

- **WHEN** the host has a durable intent but no confirmed field readback
- **THEN** recovery checks the original window, process, control and value without writing
- **AND** conflicting or missing evidence leaves the outcome unverified

#### Scenario: Loss of authority

- **WHEN** a person pauses, takes over, changes accounts or moves away from an active delegation
- **THEN** no later model prediction may authorize a new action or capture
- **AND** returning to the original conversation requires explicit confirmation to continue

### Requirement: One proposal and one result

The advisor SHALL allow its model to choose the tool and summarize the authorized task.
The system SHALL register acceptance before delivery and keep the original conversation
until its final report has been received.

#### Scenario: A proposal is presented twice

- **WHEN** the same user accepts an identical proposal more than once
- **THEN** only the first accepted request can initiate a run

#### Scenario: Clarification

- **WHEN** the runner needs more information
- **THEN** it asks the user first and forwards a text question only on explicit direction
- **AND** neither the question nor the answer is a user statement or new permission

#### Scenario: Web view

- **WHEN** the same account checks a delegation on the Web
- **THEN** it sees status and the necessary result without a screen image or control channel

#### Scenario: Retry delivery

- **WHEN** delivery is interrupted
- **THEN** the original device may resend only the existing result
- **AND** a duplicate report cannot repeat desktop work or recreate a deleted conversation
