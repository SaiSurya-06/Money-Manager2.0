const express = require('express');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const app = express();
const PORT = process.env.PORT || 3000;
const DATA_FILE = path.join(__dirname, 'db.json');
const VERSION_FILE = path.join(__dirname, 'versions.json');
const AUTH_FILE = path.join(__dirname, 'auth.json');

// --- In-Memory Rate Limiter ---
const requestCounts = new Map();
const RATE_LIMIT_WINDOW_MS = 60000; // 1 minute
const RATE_LIMIT_MAX_REQUESTS = 60; // 60 requests per minute
const RATE_LIMIT_MAX_TRACKED = 5000; // addresses remembered at once

function pruneRateLimits(now) {
  for (const [ip, record] of requestCounts) {
    if (now - record.startTime > RATE_LIMIT_WINDOW_MS) requestCounts.delete(ip);
  }
  // Still full of live windows: forget the oldest rather than grow without bound.
  while (requestCounts.size >= RATE_LIMIT_MAX_TRACKED) {
    requestCounts.delete(requestCounts.keys().next().value);
  }
}

function rateLimiter(req, res, next) {
  const ip = req.ip || req.socket.remoteAddress || 'unknown';
  const now = Date.now();
  if (!requestCounts.has(ip) && requestCounts.size >= RATE_LIMIT_MAX_TRACKED) pruneRateLimits(now);
  const record = requestCounts.get(ip) || { count: 0, startTime: now };

  if (now - record.startTime > RATE_LIMIT_WINDOW_MS) {
    record.count = 1;
    record.startTime = now;
  } else {
    record.count++;
  }
  requestCounts.set(ip, record);

  if (record.count > RATE_LIMIT_MAX_REQUESTS) {
    return res.status(429).send('Error: Too many requests. Please try again later.');
  }
  next();
}

// Express labels strings text/html by default, and the app rejects HTML replies.
app.use((req, res, next) => { res.type('text/plain'); next(); });
app.use(rateLimiter);
app.use(express.text({ limit: '10mb' }));

// --- Storage Utilities ---
// A file that exists but cannot be read or parsed is an error, never an empty
// store: treating it as empty would let the next write replace every room.
function readJson(file) {
  if (!fs.existsSync(file)) return {};
  return JSON.parse(fs.readFileSync(file, 'utf8'));
}

// Writes a temporary file and renames it over the real one, so a failed write
// leaves the previous contents intact. Throws on failure.
function writeJson(file, data) {
  const staged = file + '.tmp';
  fs.writeFileSync(staged, JSON.stringify(data), 'utf8');
  fs.renameSync(staged, file);
}

// Runs a route, answering 500 (and never an acknowledgement) if storage fails.
function guarded(handler) {
  return (req, res) => {
    try {
      return handler(req, res);
    } catch (e) {
      console.error('Storage error:', e && e.code ? e.code : 'unknown');
      return res.status(500).send('Error: Storage unavailable');
    }
  };
}

const KEY_PATTERN = /^[a-zA-Z0-9_-]{1,128}$/;
// Partial uploads are kept under `<key>_chunks`; that name is never a room key.
const validKey = (key) => typeof key === 'string' && KEY_PATTERN.test(key) && !key.endsWith('_chunks');

// The token travels in a header so it stays out of URLs and access logs. The
// old query parameter is read only while the owner sets ALLOW_QUERY_TOKEN=true.
function tokenOf(req) {
  const header = req.headers && req.headers['x-auth-token'];
  if (typeof header === 'string' && header) return header;
  const query = req.query && req.query.auth_token;
  if (process.env.ALLOW_QUERY_TOKEN === 'true' && typeof query === 'string' && query) return query;
  return undefined;
}

const hashToken = (token) => crypto.createHash('sha256').update(token).digest();

function tokenMatches(stored, token) {
  const expected = Buffer.from(stored, 'hex');
  const actual = hashToken(token);
  return expected.length === actual.length && crypto.timingSafeEqual(expected, actual);
}

// Reads never register a key: only a write may claim it.
function canRead(key, token) {
  const stored = readJson(AUTH_FILE)[key];
  if (!stored) return true;
  return !!token && tokenMatches(stored, token);
}

function authoriseWrite(key, token) {
  const auths = readJson(AUTH_FILE);
  if (!auths[key]) {
    if (token) {
      auths[key] = hashToken(token).toString('hex');
      writeJson(AUTH_FILE, auths);
    }
    return true;
  }
  return !!token && tokenMatches(auths[key], token);
}

function healthResponse(req, res) {
  return res.send(req.query.client === '2' ? 'ok:post-v1' : 'ok');
}

function readKey(req, res) {
  const { key, since_version } = req.query;
  if (!key) return res.status(400).send('Error: Missing key parameter');
  if (!validKey(key)) return res.status(400).send('Error: Invalid key');
  if (!canRead(key, tokenOf(req))) {
    return res.status(401).send('Error: Unauthorized access to sync room');
  }

  const db = readJson(DATA_FILE);
  if (db[key] === undefined) return res.send('404');

  if (since_version && parseInt(since_version) > 0) {
    const versions = readJson(VERSION_FILE);
    const keyVersion = versions[key] || 0;
    if (keyVersion <= parseInt(since_version)) {
      return res.send(JSON.stringify({ changes: [], version: keyVersion, isIncremental: true }));
    }
    return res.send(JSON.stringify({ changes: db[key], version: keyVersion, isIncremental: true }));
  }
  res.send(db[key]);
}

// Get data (full or incremental by version)
app.get('/sync', guarded((req, res) => {
  if (req.query.action === 'test') return healthResponse(req, res);
  return readKey(req, res);
}));

// Backward compatibility endpoint for GET /?action=get
app.get(['/', '/api'], guarded((req, res) => {
  const { action, key } = req.query;
  if (action === 'test') return healthResponse(req, res);
  if (action === 'get' || key) return readKey(req, res);
  res.send('ok');
}));

// Set data (full or chunked)
app.post(['/', '/api', '/sync'], guarded((req, res) => {
  const { key, action, checksum } = req.query;
  const token = tokenOf(req);
  const value = req.body;

  if (!key) return res.status(400).send('Error: Missing key parameter');
  if (!validKey(key)) return res.status(400).send('Error: Invalid key');
  if (value === undefined || value === null) return res.status(400).send('Error: Missing body content');

  // A write needs a token: the first one registers the key, later ones must match it.
  if (!token && process.env.ALLOW_LEGACY_WRITES !== 'true') {
    return res.status(401).send('Error: Writes need an auth token');
  }
  if (!authoriseWrite(key, token)) {
    return res.status(401).send('Error: Unauthorized access to sync room');
  }

  const db = readJson(DATA_FILE);
  const versions = readJson(VERSION_FILE);

  if (action === 'set_snapshot') {
    if (typeof value !== 'string' || !/^[a-zA-Z0-9_-]+=*$/.test(value)) {
      return res.status(400).send('Error: Invalid snapshot');
    }
    db[key] = value;
    versions[key] = (versions[key] || 0) + 1;
    writeJson(DATA_FILE, db);
    writeJson(VERSION_FILE, versions);
    return res.send('assembled');
  }

  // Chunk assembly
  if (action === 'set_chunk') {
    const { index, total, val } = req.query;
    const idx = parseInt(index);
    const tot = parseInt(total);

    if (isNaN(idx) || isNaN(tot) || idx < 0 || idx >= tot) {
      return res.status(400).send('Error: Invalid chunk index or total bounds');
    }

    const chunkKey = `${key}_chunks`;
    if (!db[chunkKey]) db[chunkKey] = {};
    db[chunkKey][idx] = val || value;

    const receivedCount = Object.keys(db[chunkKey]).length;
    if (receivedCount === tot) {
      let assembled = '';
      for (let i = 0; i < tot; i++) {
        assembled += db[chunkKey][i] || '';
      }

      // Checksum validation
      if (checksum) {
        const computedChecksum = crypto.createHash('sha256').update(assembled).digest('hex');
        if (computedChecksum !== checksum) {
          delete db[chunkKey];
          writeJson(DATA_FILE, db);
          return res.status(400).send('Error: Chunk assembly checksum mismatch');
        }
      }

      db[key] = assembled;
      delete db[chunkKey];
      versions[key] = (versions[key] || 0) + 1;
      writeJson(DATA_FILE, db);
      writeJson(VERSION_FILE, versions);
      return res.send(`chunk_received:${idx};assembled;v:${versions[key]}`);
    }

    writeJson(DATA_FILE, db);
    return res.send(`chunk_received:${idx};partial:${receivedCount}/${tot}`);
  }

  // Integrity Checksum Validation for full payload
  if (checksum) {
    const computedChecksum = crypto.createHash('sha256').update(value).digest('hex');
    if (computedChecksum !== checksum) {
      return res.status(400).send('Error: Payload checksum mismatch');
    }
  }

  db[key] = value;
  versions[key] = (versions[key] || 0) + 1;
  writeJson(DATA_FILE, db);
  writeJson(VERSION_FILE, versions);

  res.send(JSON.stringify({ status: 'ok', version: versions[key] }));
}));

app.listen(PORT, () => {
  console.log(`Money Manager Sync Server running on port ${PORT}`);
});
