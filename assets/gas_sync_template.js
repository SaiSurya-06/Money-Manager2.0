// Google Apps Script - Money Manager Partner Sync (snapshot protocol v3)
// Deploy as: Web App | Execute as: Me | Who has access: Anyone

function doGet(e) {
  try {
    var params = (e && e.parameter) ? e.parameter : {};
    var action = params.action || '';
    
    // Quick health-check: runs without locks for instant response
    if (action === 'test') {
      return ContentService.createTextOutput(params.client === '3' ? 'ok:snapshot-v3' : params.client === '2' ? 'ok:post-v1' : 'ok')
        .setMimeType(ContentService.MimeType.TEXT);
    }
    
    if (action === 'set_chunk' && !legacyWritesAllowed()) {
      return ContentService.createTextOutput(LEGACY_WRITES_OFF).setMimeType(ContentService.MimeType.TEXT);
    }

    var sheet = getOrCreateSheet();
    
    // Read action
    if (action === 'get') {
      var key = params.key;
      if (!key) {
        return ContentService.createTextOutput('error: missing key').setMimeType(ContentService.MimeType.TEXT);
      }
      var val = getValueByKey(sheet, key);
      if (val === null || val === undefined || val === '') {
        return ContentService.createTextOutput('404').setMimeType(ContentService.MimeType.TEXT);
      }
      return ContentService.createTextOutput(val).setMimeType(ContentService.MimeType.TEXT);
    }
    
    // Write chunk action
    if (action === 'set_chunk') {
      var key = params.key;
      var index = parseInt(params.index, 10);
      var total = parseInt(params.total, 10);
      var val = params.val || '';
      
      if (!key || isNaN(index) || isNaN(total)) {
        return ContentService.createTextOutput('error: missing params').setMimeType(ContentService.MimeType.TEXT);
      }
      
      // Use LockService to prevent race conditions when both partners sync simultaneously
      var lock = LockService.getScriptLock();
      try {
        var hasLock = lock.tryLock(25000);
        if (!hasLock) {
          return ContentService.createTextOutput('error: server busy, please retry').setMimeType(ContentService.MimeType.TEXT);
        }
        
        var chunkKey = key + '_chunk_' + index;
        
        // Single chunk optimization: if total == 1, save directly to the main key
        if (total === 1) {
          setValueByKey(sheet, key, val, [chunkKey]);
          return ContentService.createTextOutput('assembled').setMimeType(ContentService.MimeType.TEXT);
        }
        
        // Save current chunk
        setValueByKey(sheet, chunkKey, val);
        
        // Re-read data to verify all chunks
        var allData = sheet.getDataRange().getValues();
        var chunkMap = {};
        for (var r = 1; r < allData.length; r++) {
          var rowKey = String(allData[r][0]);
          if (rowKey.indexOf(key + '_chunk_') === 0) {
            var cStr = String(allData[r][1]);
            if (cStr.charAt(0) === "'") { cStr = cStr.substring(1); }
            chunkMap[rowKey] = cStr;
          }
        }
        
        // Check if all chunks from 0 to total - 1 exist
        var allPresent = true;
        var fullChunks = [];
        var chunkKeysToDelete = [];
        for (var i = 0; i < total; i++) {
          var cKey = key + '_chunk_' + i;
          chunkKeysToDelete.push(cKey);
          if (!chunkMap[cKey]) {
            allPresent = false;
            break;
          }
          fullChunks.push(chunkMap[cKey]);
        }
        
        if (allPresent) {
          var fullVal = fullChunks.join('');
          // Atomically set fullVal AND remove all chunk rows in a single batch operation
          setValueByKey(sheet, key, fullVal, chunkKeysToDelete);
          return ContentService.createTextOutput('assembled').setMimeType(ContentService.MimeType.TEXT);
        }
        
        return ContentService.createTextOutput('chunk_received').setMimeType(ContentService.MimeType.TEXT);
      } finally {
        lock.releaseLock();
      }
    }
    
    return ContentService.createTextOutput('error: unknown action: ' + action).setMimeType(ContentService.MimeType.TEXT);
  } catch (err) {
    return ContentService.createTextOutput('error: ' + err.toString()).setMimeType(ContentService.MimeType.TEXT);
  }
}

// The routes used by rooms with six character codes carry no authorisation, so
// writing through them is off. If you still use such a room and accept that,
// add the script property ALLOW_LEGACY_WRITES with the value true.
var LEGACY_WRITES_OFF = 'error: this room uses the old sync protocol. Create a new room in the app.';

function legacyWritesAllowed() {
  return PropertiesService.getScriptProperties().getProperty('ALLOW_LEGACY_WRITES') === 'true';
}

function doPost(e) {
  if (e && e.parameter && e.parameter.action === 'snapshot_v3') {
    return handleSnapshotV3(e);
  }
  if (!legacyWritesAllowed()) {
    return ContentService.createTextOutput(LEGACY_WRITES_OFF).setMimeType(ContentService.MimeType.TEXT);
  }
  var params = (e && e.parameter) || {};
  var payload = e && e.postData && e.postData.contents;
  if (params.action !== 'set_snapshot' ||
      !/^[a-zA-Z0-9_-]{1,128}$/.test(params.key || '') ||
      typeof payload !== 'string' || !/^[a-zA-Z0-9_-]+=*$/.test(payload)) {
    return ContentService.createTextOutput('error: invalid snapshot').setMimeType(ContentService.MimeType.TEXT);
  }
  var lock = LockService.getScriptLock();
  if (!lock.tryLock(25000)) {
    return ContentService.createTextOutput('error: server busy, please retry').setMimeType(ContentService.MimeType.TEXT);
  }
  try {
    setValueByKey(getOrCreateSheet(), params.key, payload);
    SpreadsheetApp.flush();
    return ContentService.createTextOutput('assembled').setMimeType(ContentService.MimeType.TEXT);
  } catch (err) {
    return ContentService.createTextOutput('error: could not save snapshot').setMimeType(ContentService.MimeType.TEXT);
  } finally {
    lock.releaseLock();
  }
}

// Run from the bound editor before deploying a new private test spreadsheet.
function initializePartnerSharing() {
  var bound = SpreadsheetApp.getActiveSpreadsheet();
  if (!bound) throw new Error('Open Apps Script from the intended spreadsheet.');
  var props = PropertiesService.getScriptProperties();
  var current = props.getProperty('SPREADSHEET_ID');
  if (current && current !== bound.getId()) {
    throw new Error('This project already points to another spreadsheet. Keep the existing binding.');
  }
  props.setProperty('SPREADSHEET_ID', bound.getId());
  getOrCreateSheet('SyncData');
  getOrCreateSheet('SyncSnapshotsV3');
}

function getOrCreateSheet(name) {
  name = name || 'SyncData';
  var props = PropertiesService.getScriptProperties();
  var ssId = props.getProperty('SPREADSHEET_ID');
  var ss = ssId ? SpreadsheetApp.openById(ssId) : SpreadsheetApp.getActiveSpreadsheet();
  if (!ss) {
    throw new Error('Run initializePartnerSharing from the bound spreadsheet editor.');
  }

  var sheet = ss.getSheetByName(name);
  if (!sheet) {
    sheet = ss.insertSheet(name);
    sheet.appendRow(['Key', 'Value', 'UpdatedAt']);
    sheet.setFrozenRows(1);
    sheet.getRange('A:C').setNumberFormat('@');
  }
  return sheet;
}

function getValueByKey(sheet, key) {
  var data = sheet.getDataRange().getValues();
  
  // 1. Direct single-cell lookup
  for (var i = 1; i < data.length; i++) {
    if (String(data[i][0]) === String(key)) {
      var val = data[i][1];
      if (val === null || val === undefined || val === '') return null;
      var str = String(val);
      if (str.charAt(0) === "'") { str = str.substring(1); }
      return str;
    }
  }
  
  // 2. Multi-part lookup (if value exceeded Google Sheets 45,000 char per-cell limit)
  var parts = [];
  var partIdx = 0;
  while (true) {
    var partKey = key + '__p' + partIdx;
    var found = false;
    for (var j = 1; j < data.length; j++) {
      if (String(data[j][0]) === partKey) {
        var pVal = data[j][1];
        if (pVal !== null && pVal !== undefined) {
          var pStr = String(pVal);
          if (pStr.charAt(0) === "'") { pStr = pStr.substring(1); }
          parts.push(pStr);
          found = true;
          break;
        }
      }
    }
    if (!found) break;
    partIdx++;
  }
  
  if (parts.length > 0) {
    return parts.join('');
  }
  
  return null;
}

/**
 * High-performance batch updater:
 * Updates keys and deletes specified keys in ONE atomic memory pass.
 * Automatically splits payloads > 45,000 chars into multiple cells to avoid Google Sheets cell limits.
 * Prepends "'" to prevent Google Sheets from interpreting values as formulas.
 */
function setValueByKey(sheet, key, value, keysToDelete) {
  keysToDelete = keysToDelete || [];
  var data = sheet.getDataRange().getValues();
  var dateStr = new Date().toISOString();
  var strVal = String(value);
  
  var deleteMap = {};
  for (var d = 0; d < keysToDelete.length; d++) {
    deleteMap[keysToDelete[d]] = true;
  }
  
  var partPrefix = key + '__p';
  deleteMap[key] = true;
  
  var newRows = [];
  if (data.length > 0) {
    newRows.push(data[0]); // Header row
  } else {
    newRows.push(['Key', 'Value', 'UpdatedAt']);
  }
  
  // Filter out deleted / updated rows in memory
  for (var r = 1; r < data.length; r++) {
    var k = String(data[r][0]);
    if (!deleteMap[k] && !(k.indexOf(partPrefix) === 0 && /^\d+$/.test(k.slice(partPrefix.length)))) {
      newRows.push(data[r]);
    }
  }
  
  // Split into parts if string exceeds 45,000 characters
  var MAX_CELL_LEN = 45000;
  if (strVal.length > MAX_CELL_LEN) {
    var partIdx = 0;
    for (var offset = 0; offset < strVal.length; offset += MAX_CELL_LEN) {
      var chunk = strVal.substring(offset, offset + MAX_CELL_LEN);
      newRows.push([key + '__p' + partIdx, "'" + chunk, dateStr]);
      partIdx++;
    }
  } else {
    newRows.push([key, "'" + strVal, dateStr]);
  }
  
  // Replace the rows in one write so readers never see a cleared sheet.
  while (newRows.length < data.length) {
    newRows.push(['', '', '']);
  }
  var maxRows = sheet.getMaxRows();
  if (newRows.length > maxRows) {
    sheet.insertRowsAfter(maxRows, newRows.length - maxRows);
  }
  sheet.getRange(1, 1, newRows.length, 3).setNumberFormat('@').setValues(newRows);
}


// Version 3 uses a separate sheet so legacy GET cannot read room credentials
// or an incomplete upload. All mutations and downloads share one script lock.
function handleSnapshotV3(event) {
  var request;
  try {
    var body = event.postData.contents;
    if (body.length > 40000) return v3Reply({status: 'invalid'});
    request = JSON.parse(body);
  } catch (_) {
    return v3Reply({status: 'invalid'});
  }
  if (!request || request.protocol !== 3 ||
      !/^[A-Za-z0-9]{6,32}$/.test(request.room || '') ||
      !/^[AB]$/.test(request.slot || '') ||
      !/^[a-f0-9]{64}$/.test(request.token || '')) {
    return v3Reply({status: 'invalid'});
  }
  var lock = LockService.getScriptLock();
  if (!lock.tryLock(15000)) return v3Reply({status: 'busy'});
  try {
    var sheet;
    try {
      sheet = getOrCreateSheet('SyncSnapshotsV3');
    } catch (_) {
      return v3Reply({status: 'spreadsheet-unavailable'});
    }
    return v3Reply(processSnapshotV3(sheet, request, Date.now()));
  } catch (_) {
    return v3Reply({status: 'execution-failed'});
  } finally {
    lock.releaseLock();
  }
}

function v3Reply(value) {
  return ContentService.createTextOutput(JSON.stringify(value))
    .setMimeType(ContentService.MimeType.JSON);
}

function v3Digest(value) {
  return Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, value, Utilities.Charset.UTF_8)
    .map(function (byte) { return ('0' + (byte & 255).toString(16)).slice(-2); }).join('');
}

function v3Equal(left, right) {
  if (left.length !== right.length) return false;
  var mismatch = 0;
  for (var i = 0; i < left.length; i++) mismatch |= left.charCodeAt(i) ^ right.charCodeAt(i);
  return mismatch === 0;
}

function processSnapshotV3(sheet, request, now) {
  var base = request.room + ':' + request.slot;
  var auth = request.room + ':auth';
  var digest = v3Digest(request.token);
  var expected = getValueByKey(sheet, auth);
  // Only the host may establish the room. New invitations use a 128+ bit room ID.
  if (!expected && request.slot === 'A' && request.operation === 'begin') {
    setValueByKey(sheet, auth, digest);
    expected = digest;
  }
  if (!expected || !v3Equal(digest, expected)) return {status: 'denied'};
  var publishedKey = base + ':ready';
  var readyText = getValueByKey(sheet, publishedKey);
  var ready = readyText ? JSON.parse(readyText) : null;
  if (request.operation === 'download') {
    return ready ? {status: 'ready', manifest: ready.manifest, payload: ready.payload} : {status: 'missing'};
  }

  var id = request.id;
  if (!/^[a-f0-9]{32}$/.test(id || '')) return {status: 'invalid'};
  var prefix = base + ':' + id + ':';
  var metadataKey = prefix + 'manifest';
  var saved = getValueByKey(sheet, metadataKey);
  var manifest = saved ? JSON.parse(saved) : null;
  if (request.operation === 'begin') {
    var length = request.length;
    var count = request.count;
    var started = request.started;
    if (!Number.isInteger(length) || length < 1 || length > 4096000 ||
        !Number.isInteger(started) || Math.abs(now - started) > 86400000 ||
        !Number.isInteger(count) || count !== Math.ceil(length / 32000) ||
        !/^[a-f0-9]{64}$/.test(request.checksum || '')) return {status: 'invalid'};
    if (ready && ready.manifest.id === id) {
      return ready.manifest.checksum === request.checksum &&
          ready.manifest.length === length && ready.manifest.count === count
        ? {status: 'ok'} : {status: 'conflict'};
    }
    if (manifest) {
      return manifest.length === length && manifest.count === count &&
          manifest.checksum === request.checksum ? {status: 'ok'} : {status: 'conflict'};
    }
    // Keep this sender's previous published payload while replacing its staging session.
    if (ready && ready.manifest.started >= started) return {status: 'conflict'};
    var rows = sheet.getDataRange().getValues();
    var newerExists = rows.slice(1).some(function (row) {
      var key = String(row[0]);
      return key.indexOf(base + ':') === 0 && /:manifest$/.test(key) &&
        JSON.parse(String(row[1]).replace(/^'/, '')).started >= started;
    });
    if (newerExists) return {status: 'conflict'};
    var stale = rows.slice(1).map(function (row) { return String(row[0]); })
      .filter(function (key) { return key.indexOf(base + ':') === 0 && /^[a-f0-9]{32}:/.test(key.slice(base.length + 1)); });
    manifest = {protocol: 3, id: id, room: request.room, slot: request.slot,
      length: length, count: count, checksum: request.checksum, created: now, started: started};
    setValueByKey(sheet, metadataKey, JSON.stringify(manifest), stale);
    return {status: 'ok'};
  }
  if (ready && ready.manifest.id === id && request.operation === 'complete') {
    return {status: 'ready', checksum: ready.manifest.checksum};
  }
  if (!manifest || now - manifest.created > 86400000) return {status: 'expired'};
  if (request.operation === 'chunk') {
    var index = request.index;
    if (!Number.isInteger(index) || index < 0 || index >= manifest.count ||
        typeof request.data !== 'string' || !/^[A-Za-z0-9_-]+={0,2}$/.test(request.data) ||
        request.data.length !== Math.min(32000, manifest.length - index * 32000)) return {status: 'invalid'};
    var key = prefix + index;
    var prior = getValueByKey(sheet, key);
    if (prior && prior !== request.data) return {status: 'conflict'};
    if (!prior) setValueByKey(sheet, key, request.data);
    return {status: 'ok', index: index};
  }
  if (request.operation !== 'complete') return {status: 'invalid'};
  var all = Object.create(null);
  sheet.getDataRange().getValues().slice(1).forEach(function (row) {
    var key = String(row[0]);
    if (key.indexOf(prefix) === 0) all[key] = String(row[1]).replace(/^'/, '');
  });
  var keys = [metadataKey];
  var payload = '';
  for (var part = 0; part < manifest.count; part++) {
    var chunkKey = prefix + part;
    if (!all[chunkKey]) return {status: 'incomplete'};
    payload += all[chunkKey];
    keys.push(chunkKey);
  }
  if (!/^[A-Za-z0-9_-]+={0,2}$/.test(payload) || payload.length !== manifest.length || v3Digest(payload) !== manifest.checksum) return {status: 'corrupt'};
  setValueByKey(sheet, publishedKey, JSON.stringify({manifest: manifest, payload: payload}), keys);
  SpreadsheetApp.flush();
  return {status: 'ready', checksum: manifest.checksum};
}
