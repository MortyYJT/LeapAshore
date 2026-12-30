# LeapAshore for macOS

The SwiftUI client and the Web application use the same LeapAshore API and account. The application targets macOS 14 or later. The advisor is the first screen and Overview shows the full timeline. This release has no desktop automation, permission prompts for controlling other applications, or dependency on an external agent.

## Build and install

Run the following commands from the repository root. Building uses the current macOS SDK, Swift, Node 24 with npm and Python 3. No local Web server or database is needed for a normal build.

- `make mac-build` assembles and verifies a local application under `.build/mac/LeapAshore.app`. Repeating the command replaces that output.
- `make mac-install` builds from source and replaces only the official LeapAshore app on the Desktop. Quit the app first. The build is ad hoc signed for local use. It is not a notarized download.
- `make mac-test` checks the native windows, then exercises the API with temporary PostgreSQL, synthetic identities, and replayed advisor responses. Install the API dependencies in `api/.venv`, start Docker and pull `pgvector/pgvector:pg16` first. Run from a logged-in Mac session. Set `LEAP_READ_PUBLIC=1` to also allow the optional anonymous catalogue check. Tests do not install a client.

The app uses a single bundle identifier. Its Info.plist records the marketing version, build number and LeapSourceRevision. A dirty source checkout is labelled accordingly. Developer builds and test data are ignored by Git. Production service deployment remains independent of local app installation.

## Continuous integration

The hosted Intel Mac packages the app and runs the offline tests. It also compiles the Apple Silicon target and checks its architecture. Neither build is distributed. Run `make mac-test` on the target Mac for the full window and API checks.

## Code ownership

- `macos/LeapAshore` contains the native screens, network client, tests and packaging tools.
- `shared/Rules.ts` imports the same application, materials, deadlines and account rules used by the Web UI from `web/lib`. The build compiles these functions into a local JavaScriptCore bundle. Maintain the business rules once in TypeScript. Never copy a second Web checkout into the app.
- The packaging tools derive marks, icons and the privacy notice from Web assets in this checkout. The application does not load the Web UI.
