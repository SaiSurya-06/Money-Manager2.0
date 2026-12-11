# Partner snapshot protocol v3

The capability probe is `GET ?action=test&client=3`, which returns `ok:snapshot-v3`. New v3 rooms have a random 24-character room ID. Their shared invite includes room, endpoint, encryption password and salt. The client derives a room-scoped bearer credential with HMAC-SHA-256 and keeps it out of the URL. Android secure storage keeps encryption credentials outside the partner JSON cache. The server keeps only a hash of the bearer credential in a separate sheet.

All v3 operations use `POST ?action=snapshot_v3` with a JSON body. Fields include protocol, room, sender slot, bearer credential and operation. Google ContentService redirects are followed only to the expected HTTPS host and without the POST body.

| Operation | Fields and result |
| --- | --- |
| begin | Random snapshot ID, byte length, SHA-256, chunk count and start timestamp. The server assigns a creation timestamp. |
| chunk | Snapshot ID, index and up to 32,000 ASCII bytes. Repeating identical bytes is safe. An acknowledgment contains the index. |
| complete | Checks all indices, byte length, encoding and digest. Only then publishes the verified manifest and payload and returns its digest. |
| download | Reads the latest completed snapshot for the requested slot, or reports missing. The client independently checks the manifest and digest before validating the sender-bound encrypted envelope. |

Staging is scoped by room, slot and upload ID. A script lock serializes server mutations and reads. The newest upload for a sender can supersede an incomplete session without replacing the last good snapshot. Expired staging windows and conflicting data produce actionable failures. The client retries transient busy, timeout and network failures three times with bounded backoff. Restart or Retry Sync starts a fresh upload. The guest verifies the host before publishing its own data. The Apps Script snapshot limit is 4,096,000 encoded bytes.

Legacy six-character encrypted rooms keep the existing transport with exact read-back verification. They lack v3 staging and server authorization guarantees. Keyless invitations must be recreated. A v3 room never falls back to the legacy protocol. Incoming encrypted snapshots also need the correct signature for their slot. Private transactions, archived or private accounts, and transfers involving unshared destinations are excluded.
