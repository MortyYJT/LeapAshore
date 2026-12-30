## ADDED Requirements

### Requirement: Explicit account access

The service SHALL accept email and password, or a sign-in code, for an existing account.
Registration SHALL require a verified registration code and a new password.

#### Scenario: Existing account without a password

- **WHEN** the owner verifies a sign-in code and later sets a password with a reset code
- **THEN** both methods reach the existing subject and its original application records

#### Scenario: Revocation

- **WHEN** a password is set or reset using a matching unused email code
- **THEN** previous sessions expire and the old password no longer signs in

### Requirement: Account identity

The user SHALL be able to save or clear a name and an avatar on either device.

#### Scenario: A profile has changed on a second device

- **WHEN** an editor saves an outdated profile
- **THEN** the write is refused and the current version remains available

#### Scenario: Legacy private data

- **WHEN** only a device has a name or image
- **THEN** the device offers an explicit import before transmitting that data
