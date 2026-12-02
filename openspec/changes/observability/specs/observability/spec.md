## ADDED Requirements

### Requirement: Every advisor turn leaves a record without content

The system SHALL write one row per advisor turn and per confirm with its timing, outcome, error code,
token counts, estimated cost, tool names and tool failures, and SHALL NOT store message text, the
subject's id, or any part of an applicant's model key.

#### Scenario: A turn on the applicant's own key

- **WHEN** a turn runs on an applicant's key
- **THEN** its row says so, its cost is empty, and no column holds any part of the key

#### Scenario: The record cannot be written

- **WHEN** writing the row fails
- **THEN** the applicant's turn is unaffected and the failure is logged

### Requirement: Langfuse sees only the owner's account, without identifiers

When Langfuse keys are configured the system SHALL send the model and tool calls of turns on the site's
model account to Langfuse with no account id, client id or email, with emails and key-shaped strings
masked, and SHALL NOT send turns on an applicant's own key. Without keys nothing is sent.

#### Scenario: No keys

- **WHEN** `LANGFUSE_PUBLIC_KEY` or `LANGFUSE_SECRET_KEY` is missing
- **THEN** no Langfuse client is created and no request leaves for Langfuse

### Requirement: The owner is mailed when something breaks

The system SHALL mail `ALERT_EMAIL` when 5xx responses burst, when the reminder run fails, and when the
model provider refuses the site's account for money, at most once per kind per hour.

#### Scenario: Ten errors in five minutes

- **WHEN** the API answers 500 ten times within five minutes
- **THEN** one alert email is sent, and the eleventh error sends none

### Requirement: Admins see the running state

`GET /api/admin/status` SHALL return the counts listed in the proposal to admins only (401 signed out,
403 for applicants, as the other admin routes).

#### Scenario: An applicant asks

- **WHEN** a signed-in applicant without the admin role calls it
- **THEN** the answer is 403 and no figure is returned
