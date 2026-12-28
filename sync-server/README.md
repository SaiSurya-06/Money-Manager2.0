# Money Manager Sync Server

This directory contains the files needed to run your own Key-Value sync server for the Money Manager app, completely free.

Using a custom sync server offers:
1. **100% Privacy**: Your financial ledgers are only synced through your own private database.
2. **Reliability**: No ISP blocking or rate limit issues from shared public endpoints.

---

## Method 1: Google Apps Script (Recommended - 100% Free & No Setup)

Google Apps Script runs in the Google Cloud for free under your own Google account. It requires zero server maintenance.

The script must belong to a spreadsheet, so create the sheet first. A standalone project from script.google.com has nowhere to store data.

1. Create a blank, private Google Sheet.
2. In the sheet, open **Extensions -> Apps Script**.
3. Open `assets/gas_sync_template.js` from the repository root (or use **Partner Sharing -> Copy Script Template** in the app), copy its entire contents, and paste them over the placeholder code.
4. Click **Save**.
5. Choose `initializePartnerSharing` in the function list, click **Run**, and approve the access request. The sheet gets `SyncData` and `SyncSnapshotsV3` tabs.
6. Click **Deploy -> New deployment**, choose **Web app**, and set:
   - **Execute as**: "Me" (your Google account)
   - **Who has access**: "Anyone"
7. Click **Deploy** and copy the Web App URL ending in `/exec`.
8. In Money Manager, open **Partner Sharing**, paste the URL into **Link to Money Manager**, verify the connection, and start hosting.

---

## Method 2: Self-hosted Node.js Server

You can host the Node.js Express server on any free hosting service (like Render, Railway, fly.io) or run it locally.

### Local setup:
1. Make sure you have [Node.js](https://nodejs.org/) installed.
2. Install dependencies:
   ```bash
   npm install
   ```
3. Start the server:
   ```bash
   npm start
   ```
4. Expose the server (using localtunnel or ngrok if testing across networks) and use the endpoint URL in the app settings.


## Writes without authorisation

Rooms created by current app versions use the authorised snapshot protocol (v3) of the Apps Script. The older routes, used by rooms with six character codes, have no authorisation, so both servers refuse writes through them by default:

- Apps Script: add the script property `ALLOW_LEGACY_WRITES` = `true` to keep an old room working after you deploy this template. It enables the old read and write routes together. Creating a new room in the app is the better fix.
- Node server: a write needs an `x-auth-token` header. The first token written for a key registers it, and a read never registers one. Set the environment variable `ALLOW_LEGACY_WRITES=true` to accept writes without a token. Set `ALLOW_QUERY_TOKEN=true` only while partners still run an older app build that sends the token as an `auth_token` query parameter, then remove it.

The app sends that token on a self-hosted server, derived from the room's shared secret. Both partners need an app build that sends it in the header before you remove `ALLOW_QUERY_TOKEN`, because a room's first token locks out requests without it.

The Node server stores its data in `db.json`, `versions.json` and `auth.json` next to `server.js`. It replaces each file by writing a temporary copy and renaming it. If a file cannot be read or parsed, the server answers 500 and leaves the file untouched, so restore it from a backup instead of letting the server start over.

## Updating an existing Apps Script deployment

Use **Deploy → Manage deployments → Edit → New version** to install the bundled template on your existing deployment URL. New clients use POST for writes when the server advertises support. Existing Apps Script deployments and apps continue using the legacy chunk requests.
