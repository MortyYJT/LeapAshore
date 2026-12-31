# Execution and recovery

## Components

The sidebar opens a compact top-center bar. Speech recognition stays on the Mac.
A pause in speech sends the current on-device transcript once, even if the recognizer
has yet to mark it final. The bar shows a microphone button, a close button and
a text area. It renders all replies as text. A context menu retains pause, takeover,
termination and configuration. The bar opens without a target-selection step.
The Mac keeps the microphone active while working. Detected speech invalidates
the in-flight execution before the recognizer supplies its text. A pause sends the
correction. Physical Escape pauses the job even with another app in front.

ScreenCaptureKit captures the visible displays in global coordinates, excluding the
bar. In direct tasks the host uses the pinned MiniSkydiveKit Quartz executor,
Accessibility actions and NSWorkspace. The model chooses ordinary navigation,
selection and editing commands, including search and app changes. It receives a
new image after each action. The host checks keyboard focus or pointer targets
against the observed desktop and records pending edits before dispatch.
Delegations retain field-level Accessibility checks, pointer positioning, scrolling
and the default browser's blank tab. A separate decision checks whether an instruction from the person authorizes saving a draft and the
named button only saves a draft. The Mac checks the label and role, rejects default
buttons and records the attempt before dispatch. The rest of the run is read-only.
Verification needs visible evidence. The action protocol has no shell executor.

Use a [pinned MiniSkydive release](https://github.com/MiG-NJU/MiniSkydive/tree/534249bbfd4bccb3e56d906384c21806aca17037)
under Apache-2.0. The build downloads verified archives and wheels and ships a relocatable
interpreter, package modules and notices. The host starts the upstream text loop over
inherited pipes for one task. An adapter supplies frames, authorized operations, progress
and ephemeral history. Each request carries a run id and sequence number. Each action
consumes a frame. Direct actions require visual confirmation on a later capture.
A delegated result or a draft save requires an independent review.

A user can select a supported OpenAI API model with a personal Keychain entry, or a
[Codex app server](https://developers.openai.com/codex/app-server/) signed in with
ChatGPT. A private stdio connection is prepared while the bar listens. Each run
has its own ephemeral thread without CLI tools. Images are sent in memory.
Interrupts cancel the pending request and invalidate old replies. The connection
can serve the next instruction. Subscription voice recognition runs on the Mac.
Advisor text calls use separate non-interactive CLI invocations. Only the Mac
talks to the vision provider.

## Advisor

The existing graph supplies one optional tool to an authenticated Mac with a registered
device credential. The model chooses whether to propose it and what facts to include.
The account cookie and an opaque, device-local proof are checked for each decision,
question and receipt. The server keeps a digest of the proof. This identifies a client
installation, without hardware attestation. A web request cannot enqueue desktop work.

The selected subscription can also supply text inference for the advisor. Each pending
inference is tied to a private stream, device and conversation and expires independently.
A typed reply may request a read or proposal. It cannot grant access, perform an
application write or supply its own tool call id. This path uses the existing single API
worker. Worker loss terminates pending inference. No server-side fallback is used.

Registration, acceptance, deduplicated clarification and final delivery use three
additive PostgreSQL tables. A partial unique index limits each conversation to one open
proposal or active delegation. No heartbeat changes this state. An in-flight delegation
prevents conversation deletion. A result is immutable and retries only acknowledge
identical content. Web responses omit the full instruction, device proof and questions.

## Local safety and rollout

An advisory file lock prevents two copies sharing the same local state from executing
concurrently. SQLite commits the intended field identity and expected value digest
before a write. A missing receipt cannot cause an automatic second write. Resume
checks the original field and requires explicit user input if the result is unresolved.
The local outbox stores the minimal result before sending it. Account changes discard
in-memory access to the other account's records.

Deploy the API and Web together. Older clients omit the native fields. If the API
predates device registration, ordinary personal-key chat remains available without the
tool. Keep the last working image and verified pre-deploy backup. An active delegation
blocks a destructive schema downgrade. End and report active work on its original
device before a planned downgrade. A missing device credential needs manual recovery.

Build a disk image from the merged source, verify the runtime from a read-only mount and
install those exact bytes. Recheck the public download against that image's SHA-256.
An ad hoc signature may require macOS to ask for permissions after a rebuild.
