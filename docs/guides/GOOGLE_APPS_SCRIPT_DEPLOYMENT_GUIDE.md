# Deploy Partner Sharing protocol v3

## New synthetic-data deployment

1. Create a blank private Google Sheet. Open **Extensions → Apps Script**. Replace the placeholder with the complete [bundled script](../../assets/gas_sync_template.js), also available under **Partner Sharing → Copy Script Template** in the candidate app.
2. Save. Select `initializePartnerSharing` in the editor, click **Run**, and grant Sheets access as the owner. Confirm the intended sheet has `SyncData` and `SyncSnapshotsV3` tabs. Keep the spreadsheet private.
3. Choose **Deploy → New deployment → Web app**. Set **Execute as → Me** and **Who has access → Anyone**, if allowed by Google Workspace policy. The Android client uses the Web App without a Google sign-in session.
4. Copy the deployment URL ending in `/exec`. Open it in an incognito window with `?action=test&client=3` appended. Expect `ok:snapshot-v3`.
5. Open Partner Sharing on the host and select **Verify Connection → Start Hosting**. The candidate probes spreadsheet access before uploading the first snapshot. Send the invitation privately only after the first upload succeeds. On a second Android device, join and verify each side sees only the intended shared records.
6. Change shared records independently on both devices. Verify updates in both directions, retry an interrupted upload, and check exact personal balances and transaction counts before and after sync and disconnect. Use synthetic accounts on both devices.

## Existing deployment

Preserve a private backup of the spreadsheet and record the deployed version before updating. Keep the current `SPREADSHEET_ID` script property if it points to the intended private sheet. If absent, run the initializer from the intended bound sheet. An initializer refusal signals an existing binding to a different sheet that should be reviewed with the owner before making any change. Deploy via **Deploy → Manage deployments → Edit → New version** to retain the `/exec` URL. Saving the script alone leaves the deployed version unchanged. To roll back, select the previous deployment version and preserve both data tabs.

## Sanitized investigation

Run `python3 scripts/probe-partner-deployment.py` and paste the authorized deployment URL into the hidden prompt. The probe prints method, status, classified content type, safe redirect category and known capability status. The empty snapshot POST should return JSON `{"status":"invalid"}`. This reaches the v3 route before it checks spreadsheets or credentials. The candidate's authenticated preflight exercises the snapshot sheet by requesting a download from a fresh room. The expected `denied` response confirms the script reached the sheet without registering the room. Only the subsequent host upload can register it.

For a failed Android attempt, record the local timestamp and zone, installed build, stage shown on screen, deployment version, execution type and sanitized exception category from **Apps Script → Executions**. Note whether the execution was absent, successful or failed. Share status, MIME type and redirect host category where available. Omit deployment identifiers, redirect query strings, room credentials, invitations and financial payloads.

An authorized test against the owner's supplied deployment passed capability, POST routing and a synthetic exchange. See the [incident evidence](../reports/incident/PARTNER_SYNC_ROOT_CAUSE_ANALYSIS.md).
