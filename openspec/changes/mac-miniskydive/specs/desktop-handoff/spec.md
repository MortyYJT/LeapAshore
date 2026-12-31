## ADDED Requirements

### Requirement: Native control needs local authority

The native Mac client SHALL start an independent task only from explicit user input or
an authorized proposal for the current Mac. It SHALL keep the action scope, device,
person and current task bound throughout execution.

#### Scenario: Independent launch

- **WHEN** the user opens a new sidebar task
- **THEN** the panel starts with an empty goal and no prior advisor context
- **AND** a top-center bar starts listening and accepts typing without a selection screen
- **AND** a pause sends the current speech transcript once without waiting for a final result or a click
- **AND** switching to typing before the pause keeps the words editable and cancels voice submission
- **AND** only the microphone and close buttons appear by default and replies are text only

#### Scenario: Interrupt a desktop action by voice

- **WHEN** the user begins speaking during active execution
- **THEN** the Mac stops dispatching actions before the new transcript is ready
- **AND** late answers to the cancelled instruction cannot issue another input
- **AND** a pause in speech sends the correction while the microphone stays open

#### Scenario: Work in the requested application

- **WHEN** the person asks the bar to use an application or search a website
- **THEN** the Mac may open the application or web address and navigate using keyboard and pointer events
- **AND** a requested pointer move uses display coordinates and checks the physical pointer position
- **AND** filling a field alone does not authorize a search or final application submission

#### Scenario: Run across the desktop

- **WHEN** a user gives a task with the required system permissions and a configured model
- **THEN** the Mac sends the visible desktop directly to that model without a window picker
- **AND** a point on a secondary display resolves to the correct visible control

#### Scenario: Explicit draft save

- **WHEN** a user authorizes a separate draft save and the visible button has only that effect
- **THEN** the host records one attempt and checks fresh evidence before reporting success
- **AND** a missing receipt cannot cause a repeated press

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
