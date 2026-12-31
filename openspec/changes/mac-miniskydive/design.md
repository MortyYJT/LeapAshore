# Execution and recovery

## Components

The sidebar opens a compact top-center bar. Speech recognition stays on the Mac.
A pause in speech sends the current on-device transcript once, even if the recognizer
has yet to mark it final. The bar shows a microphone button, a close button and
a text area. It renders all replies as text. A context menu retains pause, takeover,
termination and configuration. The bar opens without a target-selection step.

ScreenCaptureKit captures the visible displays in global coordinates, excluding the
bar. Before acting, the native host compares a fresh image near the proposed point
and resolves the visible application there. Accessibility identifies the actual field
and reads it back. The model can scroll an identified region. If the user requests
it, the host can open the default browser's New Tab menu action once and move the
system pointer. These actions take no URL or arbitrary keystroke. Each open attempt
is recorded before dispatch and pointer movement is checked locally. A separate decision
checks whether an instruction from the person authorizes saving a draft and the
named button only saves a draft. The Mac checks the label and role, rejects default
buttons and records the attempt before dispatch. The rest of the run is read-only.
Verification needs visible evidence. No arbitrary keystrokes, clipboard access,
general-purpose presses or shell commands are exposed to the model.

Use a [pinned MiniSkydive release](https://github.com/MiG-NJU/MiniSkydive/tree/534249bbfd4bccb3e56d906384c21806aca17037)
under Apache-2.0. The build downloads verified archives and wheels and ships a relocatable
interpreter, package modules and notices. The host starts the upstream text loop over
inherited pipes for one task. An adapter supplies frames, authorized operations, progress
and ephemeral history. Each request carries a run id and sequence number. Each action
consumes a frame. Completion requires an independent check on a later capture.

A user can select a supported OpenAI API model with a personal Keychain entry, or a
[non-interactive Codex invocation](https://developers.openai.com/codex/noninteractive/)
signed in with ChatGPT. The CLI owns its login. Its short-lived supervisor passes a
single image through a private descriptor, closes the process group on loss of the host
and returns a bounded response. Only the Mac talks to the vision provider.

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
