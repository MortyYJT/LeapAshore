# LeapAshore for macOS

The SwiftUI client and the Web application use the same LeapAshore API and account. The
application targets macOS 14 or later. The first downloadable build targets Apple Silicon.
The Mac runs [MiniSkydive](https://github.com/MiG-NJU/MiniSkydive/tree/534249bbfd4bccb3e56d906384c21806aca17037)
from its own bundle when a task starts. It does not need CUP, a separate MiniSkydive
installation or a background desktop service.

## Start a task

1. Open the gray flower and pointer at the right of the sidebar account row. A new task
   starts blank. During a task the button brings its panel back.
2. Choose **配置视觉服务**. For **ChatGPT 订阅 · Codex**, sign in with ChatGPT in the
   [official Codex CLI](https://developers.openai.com/codex/auth/). The Mac verifies the
   signed CLI and uses [headless execution](https://developers.openai.com/codex/noninteractive/).
   For the OpenAI API options, enter a personal key in the panel. A signed-in user's
   key goes to the Mac Keychain under the account and vision endpoint. A guest's key
   lasts only for this app session. Vision and advisor credentials are separate.
3. Grant Screen Recording and Accessibility to the installed application, then recheck
   permissions. macOS may request a restart or a new grant for an updated ad hoc build.
   Select one visible window. Choose viewing only to prevent any field edits or scrolling.
4. Type the goal or use the microphone for on-device Mandarin or English dictation.
   Microphone and speech recognition permissions are requested on first use. On-device
   availability depends on the system and language. Check the draft and press start.
   Any necessary images of the selected window go directly to the selected provider.
   Remove unrelated private information from the window first.
5. Pause, take over or end in the panel. If the foreground window, page or layout has
   changed, review the target before continuing. A lost write receipt means the original
   field must be checked first. After interruption use **恢复上次中断** for an independent
   task, or open the original delegation under **模型与委派**.

The Mac may locate, replace and read back a normal writable text field. The website may
automatically save an edit. Use viewing only when changes must stay local. Handle sign-in,
verification codes, save buttons, file selection, uploads, declarations, submission,
signature and payment yourself. The model has no general button, key or paste operation.
An on-screen readback does not establish that a school received or saved anything.

For a manual save or upload, choose **我来操作**. If signed in, select a specific
material version in the panel. The Mac checks the byte count and SHA-256 before
offering a drag. Confirm the recipient and field, then drag the file yourself. A site
may start uploading immediately. The model receives no file bytes. You can request
a read-only check of the displayed result. A filename alone does not verify delivery.

## Delegate from the advisor

Sign in and open **模型与委派**. Choosing **使用 ChatGPT 订阅** for the advisor allows
read-only queries and delegation proposals. Text inference uses the local CLI and sends
the relevant conversation and retrieved information to OpenAI. The server coordinates
the advisor's tools. It never receives the CLI login or screen images. A supported
personal advisor key also enables proposals. Ordinary site-funded chat cannot start
desktop work.

Describe the goal in natural language. If the advisor proposes a task, review its
instruction and choose a vision model, scope and window. Only **启动 MiniSkydive**
on the original Mac accepts that proposal. Switching conversations or leaving the
advisor pauses it. Select the original entry from the menu and explicitly continue.
A clarification stays on this Mac unless you ask to forward that question. Check any
answer before using it. If a final report fails to arrive, retry delivery from the
panel or card. Delivery does not replay an action. The Web shows status and a brief
result without the target window, task instructions or control buttons.

## Build and install

Run from the repository root after unsetting `NODE_ENV` and `NODE_DEBUG`. Building uses
the full Xcode toolchain, Node 24 with npm and Python 3. A normal build requires network
access to GitHub and PyPI on a cold cache. The [runtime builder](../macos/LeapAshore/SkydiveRuntime/build.sh)
pins the source archive and interpreter digests. Wheels have a [hash lock](../macos/LeapAshore/SkydiveRuntime/requirements.lock).
Included licenses and the upstream commit are listed in `Contents/Resources/SkydiveRuntime/Sources.txt`.
No local Web server or database is needed for a normal build.

- `make mac-build` assembles and verifies a local application under `.build/mac/LeapAshore.app`. Repeating the command replaces that output.
- `make mac-dmg` builds the client and creates an architecture-specific disk image and checksum under `.build/mac`. It mounts the image read-only, checks its signature, architecture and source, and imports the bundled runtime.
- `make mac-verify-dmg DMG="path/to/image.dmg" SHA256="expected-digest"` repeats those checks on a downloaded image. Use a checksum supplied separately by the release.
- `make mac-install-dmg DMG="path/to/image.dmg" SHA256="expected-digest"` installs the verified image of the current revision on the Desktop. Quit the client first. This command never rebuilds the app.
- `make mac-install` builds from source and replaces only the official LeapAshore app on the Desktop. Quit the app first. The build is ad hoc signed for local use. It is not a notarized download.
- `make mac-test` uses a test-only build for the window checks, then exercises the API with temporary PostgreSQL and Redis, synthetic identities and replayed advisor responses. Prepare [the API environment](../README.md#running-locally) and [local Docker services](../README.md#checks) first. Run from a logged-in Mac session without starting `make dev`. Tests do not install a client. Public catalogue access is outside this isolated check.

To check the public catalogue anonymously, run `make mac-build` first. The following command reads published data and does not sign in.

```sh
LEAP_READ_PUBLIC=1 LEAP_TEST_ASSETS="$PWD/.build/mac/LeapAshore.app/Contents/Resources" \
  swift test --package-path macos/LeapAshore --scratch-path .build/mac/build \
  --filter testPublicCatalogueAndAdvisorStatus
```

The app uses a single bundle identifier. Its Info.plist records the marketing version, build
number, LeapSourceRevision and LeapMiniSkydiveRevision. Dirty client sources are labelled.
The release uses an ad hoc signature. 本版 Mac 客户端未使用 Developer ID 签名，未经 Apple 公证。macOS 可能阻止打开从互联网下载的应用。

## Optional live acceptance

These checks use real subscription quota. Run only with the account holder's permission.
Build with `make mac-build`, run `bash macos/LeapAshore/Tools/prepare-form.sh` and open
the printed application. This standalone AppKit form has two editable fields and a
submission counter. Closing it discards the data. It is excluded from the shipped client.
Keep the form visible and use its numeric WindowServer id below. Both checks require
permission to capture the selected window and use Accessibility. They check the id and
bundle identifier before making a model request.

```sh
assets="$PWD/.build/mac/LeapAshore.app/Contents/Resources"
LEAP_LIVE_CODEX=1 LEAP_LIVE_FORM="$window_id" LEAP_TEST_ASSETS="$assets" \
  swift test --package-path macos/LeapAshore --scratch-path .build/mac/build \
  -Xswiftc -DLEAP_LIVE_CHECKS --filter LiveWindowTests
LEAP_LIVE_CODEX=1 LEAP_LIVE_FORM="$window_id" LEAP_TEST_BUNDLE="$assets" \
  api/.venv/bin/python -IB api/tests/clients.py live-mac
```

The second check uses a disposable API, PostgreSQL, Redis, synthetic account and mail
inbox. It exercises real advisor inference, a user-directed question, a conversation
switch, explicit resume and final delivery. The test invokes the native handlers. Also
check the released application's actual sidebar, permissions and exit separately.
Observe both fields and the submission counter on the form itself.

## Continuous integration

The hosted Intel Mac packages the app and runs the selected offline account, desktop,
runtime and shared-rule tests listed in [CI](../.github/workflows/ci.yml). It compiles
the window checks without opening the app and checks the architecture of the Apple
Silicon build. Neither hosted build is distributed. Run `make mac-test` on the target
Mac for the full window and API checks.

## Code ownership

- `macos/LeapAshore` contains the native screens, network client, tests and packaging tools.
- `shared/Rules.ts` imports the same application, materials, deadlines and account rules used by the Web UI from `web/lib`. The build compiles these functions into a local JavaScriptCore bundle. Maintain the business rules once in TypeScript. Never copy a second Web checkout into the app.
- The packaging tools derive marks, icons and the privacy notice from Web assets in this checkout. The application does not load the Web UI.
