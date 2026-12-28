# AI Proxy human-in-the-loop test procedures

These cases replace the loopback-origin and disposable-guest harnesses (`ProxyForwardingVerification`, `ProxyCaptureTransportVerification`). They exercise the **deployed** proxy on this host instead of test fixtures. Bill decided this on 2026-11-28: no special fixtures for these groups.

## How it works

1. **Preconditions.** The operator (Bill) states the preconditions of a run in chat. For example: "ATTEST HITL-PRE: AceOutpost is running AIProxy 0.1.4 (commit `<sha>`) on UTAT022; the 0.1.4 interception root is trusted."
2. **Chat probes.** A designated chat runs the probes that need no credential: `HITL-01`, `HITL-03`, `HITL-04`, and the listener half of `HITL-14`. They use `Invoke-AIProxyHitlProbe.ps1`.
3. **Operator probes.** The operator runs the probes that need a real proxy client credential, in their own terminal: `HITL-05`–`08`, `HITL-12` and `HITL-13`. The script resolves each credential by SecretName inside itself and prints only status lines. **A chat never runs these and never sees a credential.**
4. **Client cases.** For `HITL-09`–`11`, the operator uses the real clients (Claude Code, Claude Desktop, Codex) through the proxy and reports what they saw.
5. **Attestation.** The operator attests each case in a chat message, in the form `ATTEST <case> <PASS|FAIL>: <what was observed>`.
6. **Recording.** The recording chat copies each attestation **verbatim** into the record with `Add-AIProxyHitlAttestation.ps1`, citing the probe results JSON as evidence where there is one. The record and the results files live under `%ARTIFACTS_PATH%\AgentWork\AIProxy-HumanInTheLoop\`, never in the repository.
7. **Running the tests.** Set `ATAP_AIPROXY_HITL_RECORD` to the record and run the unit tests. Each attested test then:
   - passes for a `Pass` entry about the product version under test, made within 30 days;
   - fails for a `Fail` entry;
   - is skipped with this file's name when its case has no entry.

Without `ATAP_AIPROXY_HITL_RECORD`, every attested test is skipped with that reason, so ordinary builds are unaffected.

Rules for every case:

- The proxy listens only on `127.0.0.1:50055`. Probes go only there; the local-host permission covers them.
- No case installs, removes or reads a certificate or private key. No case edits the binding file or the pins.
- A case that needs the service stopped or restarted (`HITL-02`, `HITL-14`) is done by the operator, in a window the operator chooses.

## Cases

| Case | Replaces (harness group) | Who | Procedure | Pass when |
| --- | --- | --- | --- | --- |
| HITL-01 | listener starts (Forwarding, CaptureTransport) | chat | `Invoke-AIProxyHitlProbe.ps1 -Case HITL-01` | One IPv4 listener on 127.0.0.1:50055. The latest Application event 42110 says `PASS`, and event 42111 follows it. |
| HITL-02 | unwired runtime fails before opening the socket | operator | Optional and disruptive. While the service runs without a valid admission (for example, during a planned window with the binding unavailable), check that event 42110 says `FAIL`, no 42111 follows, and HITL-01's listener check finds none. Then restore. | 42110 `FAIL`, no 42111, no listener. In-process coverage exists: `AdmissionLifecycleTests`. |
| HITL-03 | missing proxy credentials; unauthenticated CONNECT | chat | `-Case HITL-03` | `407` |
| HITL-04 | invalid tunnel credential | chat | `-Case HITL-04` (a synthetic wrong credential, not a secret) | `403` (`407` accepted) |
| HITL-05 | unlisted provider path | operator | `-Case HITL-05 -CodexSecretName <name>` | `403` |
| HITL-06 | tunnel denials: wrong identity, port or host | operator | `-Case HITL-06` with all three SecretNames | all four `403` |
| HITL-07 | Claude startup exception: exact probe allowed, other client and query refused | operator | `-Case HITL-07 -ClaudeCodeSecretName <name> -CodexSecretName <name>`. Sends one real `GET /api/hello` to Anthropic. | allowed probe returns an upstream status (not 403); the codex and query variants return `403` |
| HITL-08 | CONNECT authority / SNI mismatch | operator | `-Case HITL-08 -ClaudeCodeSecretName <name>` | TLS is refused before any request |
| HITL-09 | authenticated HTTPS provider request; Claude Code JSON (transport half) | operator | Run one Claude Code prompt through the proxy. | The prompt completes; no proxy error appears in the client. |
| HITL-10 | desktop opaque tunnel; Claude Desktop SSE and relay (transport half) | operator | Use Claude Desktop through the proxy: open the app, which uses the `claude.ai` tunnel, and stream one reply. | The app loads and the reply streams to completion. |
| HITL-11 | legacy WebSocket over HTTP/1.1 and RFC 8441; Codex WebSocket exchanges (transport half) | operator | Run one Codex task with at least two turns through the proxy. | Both turns complete. **Partial equivalent:** this cannot show which HTTP version carried the WebSocket, or the per-exchange correlation. |
| HITL-12 | unlisted WebSocket path | operator | `-Case HITL-12 -CodexSecretName <name>` | refused with `403` |
| HITL-13 | HTTP/2 ALPN and RFC 8441 setting advertised | operator | `-Case HITL-13 -CodexSecretName <name>` | `h2` negotiated and `SETTINGS_ENABLE_CONNECT_PROTOCOL=1` |
| HITL-14 | listener closes within the stop budget | operator, then chat | The operator stops the AceOutpost service and says when. The chat then runs `-Case HITL-01`. Restart afterwards. | Listener gone within 4 seconds of the stop; restart passes HITL-01 again. |

## Not covered by a human-in-the-loop case

These stay skipped tests, and their reasons are written in the tests:

- **Capture observations:**
  - Denials admit no observation.
  - Policy-excluded capture.
  - Oversized request bounds.
  - The full observation queue.
  - The byte, digest and usage halves of the Claude Code, Claude Desktop and Codex cases.

  Capture is not wired: `AiProxyAdmissionLifecycle` constructs the runtime without an `AiProxyCaptureObserver`, so no deployed build records anything. When it is wired, add a case that reads the capture store after the matching client exchange.
- **What the origin received:** that it got no proxy credential and only the expected payload. Proving this needs a controlled origin, which was declined.

## Record format (`ATAP_AIPROXY_HITL_RECORD`)

```json
{
  "schemaVersion": 1,
  "productVersion": "0.1.4",
  "productCommit": "<sha>",
  "host": "UTAT022",
  "cases": [
    {
      "id": "HITL-09",
      "result": "Pass",
      "attestedBy": "Bill",
      "attestedAtUtc": "2026-11-29T14:05:00Z",
      "attestation": "ATTEST HITL-09 PASS: …",
      "recordedBy": "<chat name and session id>",
      "evidence": "<probe results path or chat message reference>"
    }
  ]
}
```

- `productVersion` must equal the product assembly's `AceOutpost.BoltOnReleaseVersion`.
- A later entry for the same case supersedes an earlier one.
- `result` is `Pass`, `Fail` or `NotRun`. `NotRun` keeps the test skipped.
