# LeapAshore for macOS

The SwiftUI client and the Web application use the same LeapAshore API and account. The
application targets macOS 14 or later. The first downloadable build targets Apple Silicon.
The Mac runs [MiniSkydive](https://github.com/MiG-NJU/MiniSkydive/tree/534249bbfd4bccb3e56d906384c21806aca17037)
from its own bundle when a task starts. It does not need CUP, a separate MiniSkydive
installation or a background desktop service.

## Start a task

1. Click the gray flower and pointer beside the sidebar account. The small bar opens at
   the top center of the screen. Allow the microphone and speech recognition on first
   use. Speak a request. After roughly 0.8 seconds of silence, the bar sends the words
   recognized so far without waiting for a final transcript or a click. Use
   the microphone button or **⌘D** to switch to typing and press Return to send.
   The microphone stays open during execution. Start speaking to interrupt the
   current action sequence. A correction takes effect at the next pause. Machine
   noise can also interrupt a task. Press **Esc** to pause from another application.
   The other button closes the bar. Replies and questions appear as text only.
   Mandarin is the default. Right-click the bar to switch to English.
2. Allow Screen Recording and Accessibility for the installed app. macOS can request a
   restart or new permissions after an ad hoc update. Hide private content first. The
   model receives the visible desktop across displays, excluding the bar. It can work
   across visible windows. There is no window picker.
3. A stored vision model is used directly. With no prior configuration, an official
   [Codex CLI signed in with ChatGPT](https://developers.openai.com/codex/auth/) can use
   the [Codex app server](https://developers.openai.com/codex/app-server/). The Mac
   checks the CLI signature and login, then opens a private connection when the bar appears.
   The voice input stays on the Mac. The subscription receives text and desktop images.
   Visual decisions still depend on the model and network. Right-click the bar and choose **视觉服务**
   to configure an OpenAI API key if needed. A signed-in user's key is stored in Keychain under that account and
   endpoint. A guest's key lasts for the app session. A failed provider call never
   switches the task to a different provider.
4. Right-click the bar to pause, take over or end. Select **仅查看** before a task to prevent changes.
   If an action is interrupted, the next step checks the result without repeating it.
   Use **恢复上次中断的任务** for an independent task or return to the original delegation.

Direct tasks can open installed apps and web addresses, search, select controls, type,
scroll, double-click, right-click, drag within a display and use keyboard shortcuts.
The model decides which step serves your instruction. The Mac uses Accessibility
where supported and MiniSkydiveKit for keyboard and pointer events. Some actions
move the actual pointer. A new image lets the model check each step.

Advisor delegations keep narrower controls. The Mac can open a blank browser tab,
move the pointer, scroll, replace ordinary text and read it back. A website may automatically
save changes while typing. If explicitly requested, the Mac can press one identified
draft-save button after checking its effect. It then looks for visible confirmation.
An unclear result is left for review. Handle login, verification codes, file transfer,
declarations, signature, payment and final submission yourself. An on-screen result
cannot establish receipt by a school.

For a manual save or upload, right-click and choose **接管**, then **指定材料与操作核对**.
If signed in, select a specific material version in the panel. The Mac checks the byte count and SHA-256 before
offering a drag. Confirm the recipient and field, then drag the file yourself. A site
may start uploading immediately. The model receives no file bytes. You can request
a read-only check of the displayed result. A filename alone does not verify delivery.

## Delegate from the advisor

Sign in and open the advisor. With no saved advisor key or prior choice, the client
detects an available local ChatGPT login. The advisor menu shows the active subscription
and lets you enable or disable it. This mode supports read-only queries and proposals. Text inference uses the local CLI and sends
the relevant conversation and retrieved information to OpenAI. The server coordinates
the advisor's tools. It never receives the CLI login or screen images. A supported
personal advisor key also enables proposals. Ordinary site-funded chat cannot start
desktop work.

Describe the goal in natural language. If the advisor proposes a task, review its
instruction. Only **启动 MiniSkydive**
on the original Mac accepts that proposal. Switching conversations or leaving the
advisor pauses it. Select the original entry from the menu and explicitly continue.
A clarification stays on this Mac unless you ask to forward that question. Check any
answer before using it. If a final report fails to arrive, retry delivery from the
panel or card. Delivery does not replay an action. The Web shows status and a brief
result without the desktop image, task instructions or control buttons.

## Build and install

Run from the repository root after unsetting `NODE_ENV` and `NODE_DEBUG`. Building uses
the full Xcode toolchain, Node 24 with npm and Python 3. A normal build requires network
access to GitHub and PyPI on a cold cache. The [runtime builder](../macos/LeapAshore/SkydiveRuntime/build.sh)
pins the source archive and interpreter digests. The build extracts the matching Swift types and
Quartz executor into the ignored build cache before running SwiftPM. For an initial standalone
SwiftPM build, run `bash macos/LeapAshore/SkydiveRuntime/build.sh --prepare-kit` first. Wheels have a [hash lock](../macos/LeapAshore/SkydiveRuntime/requirements.lock).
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

### When an update still shows missing permissions

An ad hoc build can have the same name and bundle identifier as a previous version
while macOS still checks the old code signature. If the app still reports missing
access after a restart and the switches are on, quit it and remove the old entries
in Privacy & Security. If necessary, clear only the affected decisions for this app.

```sh
tccutil reset ScreenCapture site.mortyyjt.leapashore.desktop
tccutil reset Accessibility site.mortyyjt.leapashore.desktop
```

These commands clear the previous choices. Reopen the installed app and grant access
when macOS asks. Keep using that copy of the app.

## Optional live acceptance

These checks use real subscription quota. Run only with the account holder's permission.
Build with `make mac-build`, run `bash macos/LeapAshore/Tools/prepare-form.sh` and open
the printed application. This separate AppKit form has two fields and in-memory save and
submit counters. The backgrounds cover ordinary windows on each display. Escape closes
the form and removes the backgrounds. Keep the form visible and use its WindowServer
id below. The checks require Screen Recording and Accessibility. They validate the QA
window and check the desktop covering before and after each capture. A live-test
filter preserves the full display coordinates and includes only the synthetic process
to keep private floating utilities out of the model request. Both the filter and the
fixture are excluded from the shipped client.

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
Observe both fields and both counters on the form itself. To exercise one authorized
draft save as part of the second check, also set `LEAP_LIVE_SAVE=1`.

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
