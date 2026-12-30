# Account access across the web and Mac

The original flow treats the first verified email as registration. A returning user has no
password option, and their chosen name and picture never leave the original device.

Keep the existing subject, email verification, session cookies and deletion path. Give
registration, sign-in and password recovery distinct actions. Add optional credentials to
existing accounts without asking users to register again. Synchronize the identity selected
by the account owner. Existing local pictures and names require an explicit import.

This change affects account access only. It does not move applications, merge accounts by
name, sync provider keys, or give the website any desktop permissions.
