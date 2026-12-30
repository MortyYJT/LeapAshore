# Compatibility and rollout

- Extend the existing accounts and login_codes tables with additive, defaulted or nullable
  columns. No change to an account id, client id, role or live session on upgrade. Existing
  clients retain the original code contract during rollout. Version 2 clients always
  specify the purpose of a code. A sign-in code cannot register or reset a password.
- Treat the account as the authority for saved display information. A monotonically
  increasing version distinguishes an untouched profile from an intentional removal.
  Require both account id and the version displayed at edit time on update. Never silently
  send existing device-only identity data. Keep local appearance and provider keys local.
- Password sign-in uses Argon2id, bounded concurrent work, a generic refusal and two
  database-backed rate limits. Password changes require a fresh, single-use reset code
  and invalidate all sessions. Obtain a new session by signing in again.
- Verify the previous schema with a populated account before deploying. Use normal CD
  backup and health checks. An application rollback can leave new columns in place.

## References and limits

The two sign-in actions follow the patterns in [Supabase password login](https://supabase.com/docs/guides/auth/passwords) and [email OTP](https://supabase.com/docs/guides/auth/auth-email-passwordless).
The password form accepts 15–128 Unicode code points after NFC normalization and allows
pasting, following the single-factor length guidance in [NIST SP 800-63B §3.1.1](https://pages.nist.gov/800-63-4/sp800-63b.html#passwordver).
The service uses Argon2id with 24 MiB, three iterations and one thread, and a generic
password refusal. See [OWASP password storage](https://cheatsheetseries.owasp.org/cheatsheets/Password_Storage_Cheat_Sheet.html)
and [authentication responses](https://cheatsheetseries.owasp.org/cheatsheets/Authentication_Cheat_Sheet.html#authentication-responses).
Email codes remain a separate access method. This design makes no MFA or NIST certification claim.
