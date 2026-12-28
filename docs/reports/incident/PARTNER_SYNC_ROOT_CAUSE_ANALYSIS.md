> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Partner sync root cause analysis

The owner reproduced the Build 83 errors during Android profile UAT. The host reported its upload ready, the guest showed “Connected but failed to sync initial data,” and the host subsequently reported corrupt or incomplete peer data.

A controlled client test reproduces a concrete false-success path. A legacy server can reply `assembled` while storing only part of the upload. Build 83 accepted that final acknowledgment without reading back the successful upload. Build 28 likewise used the shared legacy chunk keys and trusted successful response strings. Build 83 additionally negotiated a single POST for compatible deployments, which also accepted the acknowledgment alone. Build 83 hid the actionable guest failure behind a generic message and the UI started another sync from a simulated progress dialog.

The legacy server stores chunks under repeated sender/index keys without an upload ID or checksum. Interrupted requests from different runs can therefore contribute to one assembly. The two older templates are not evidence of which source the live Web App deploys. The endpoint and deployment version were unavailable, so the precise UAT incident cause remains unconfirmed.

An independent code review found that legacy disconnect cleanup inferred imported records from matching names and transaction fields and deleted those rows from the personal database. That cleanup and the partner-to-local account overwrite path were removed. Partner views use isolated state. [Protocol](../../architecture/PARTNER_SYNC_PROTOCOL_SPECIFICATION.md)

## Build 86 host setup incident

The exact cause of the original Android failure is still unconfirmed. The owner supplied and authorized a live synthetic-data deployment. No matching client trace or Apps Script execution record for the original failed attempt was available.

| Live stage | Sanitized observation |
| --- | --- |
| Capability | GET returned HTTP 302 to Google ContentService, then GET returned HTTP 200 `text/plain` with `ok:snapshot-v3`. |
| POST route | Empty POST returned HTTP 302 to the same ContentService host, then GET returned HTTP 200 `application/json` with `status=invalid`, as expected. |
| Credential-only preflight | An authenticated-format download for a room that did not exist returned `denied`. The script had reached the sheet and found no registered room token. Build 87 incorrectly expected `missing`; the replacement expects `denied` for preflight only. |
| Synthetic room and upload | Both slots returned `begin=ok`, valid chunk acknowledgements and `complete=ready`. A multi-chunk upload and both subsequent revisions were read back with exact encoded payload equality. |
| Interrupted upload | Completion with a missing chunk returned `incomplete`. Download returned the prior published payload, and a fresh upload then succeeded. |

This confirms the supplied deployment served v3 and had spreadsheet access during the test. It does not identify the deployment version configured on the phone at the time, the original HTTP response, or where that Android attempt stopped.

In Build 86, capability runs before spreadsheet access. A spreadsheet initialization exception and a lock timeout can both return `busy`; repeated `busy`, timeouts, and transport exceptions or HTTP 429/5xx share the same final client error. Main and Profile manifests declare Internet access. The v3 upload first uses POST, then follows Google's approved ContentService redirect with GET. Logs from the original phone and matched execution record are still needed. [Deployment and diagnostic instructions](../../guides/GOOGLE_APPS_SCRIPT_DEPLOYMENT_GUIDE.md)
