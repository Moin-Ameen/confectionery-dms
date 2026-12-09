const crypto = require('crypto');
const zlib = require('zlib');
const { ObjectId } = require('mongodb');

const { getDb, SYNC_COLLECTIONS } = require('../config/db');
const backup = require('../services/backupService');
const { applyChanges } = require('./syncController');

/** GET /api/admin/stats → record counts per collection + devices */
async function stats(req, res, next) {
  try {
    const db = getDb();
    const counts = {};
    for (const col of SYNC_COLLECTIONS) {
      counts[col] = await db.collection(col).countDocuments({ deleted: { $ne: true } });
    }
    const devices = await db.collection('devices').find({}).sort({ lastSeenAt: -1 }).toArray();
    const seq = await db.collection('counters').findOne({ _id: 'seq' });
    const meta = await db.collection('meta').findOne({ _id: 'backup' });
    res.json({ counts, devices, seq: seq ? seq.value : 0, lastBackup: meta || null });
  } catch (e) {
    next(e);
  }
}

/** GET /api/admin/backups */
async function listBackups(req, res, next) {
  try {
    res.json(await backup.listBackups());
  } catch (e) {
    next(e);
  }
}

/** POST /api/admin/backups → run a backup now */
async function runBackup(req, res, next) {
  try {
    const r = await backup.runBackup('manual');
    if (!r) return res.status(409).json({ error: 'A backup is already running' });
    return res.json(r);
  } catch (e) {
    return next(e);
  }
}

/** GET /api/admin/backups/:id → download .json.gz */
async function downloadBackup(req, res, next) {
  try {
    let id;
    try {
      id = new ObjectId(req.params.id);
    } catch {
      return res.status(400).json({ error: 'Invalid id' });
    }
    const files = await backup.listBackups();
    const f = files.find((x) => String(x.id) === String(id));
    if (!f) return res.status(404).json({ error: 'Backup not found' });
    res.setHeader('Content-Type', 'application/gzip');
    res.setHeader('Content-Disposition', `attachment; filename="${f.name}"`);
    return backup.downloadStream(id).on('error', next).pipe(res);
  } catch (e) {
    return next(e);
  }
}

/** Owner check on the server: username + password of an active owner account (same hash as the app). */
async function verifyOwner(username, password) {
  const u = String(username || '').trim().toLowerCase();
  const hash = crypto.createHash('sha256').update(`cd::${password || ''}`).digest('hex');
  const users = await getDb().collection('users').find({ deleted: { $ne: true } }).toArray();
  return users.find(
    (d) =>
      d.data &&
      String(d.data.username || '').trim().toLowerCase() === u &&
      d.data.role === 'owner' &&
      d.data.active !== false &&
      d.data.passwordHash === hash,
  );
}

// Kept as they are on restore: audit trail must survive.
const RESTORE_SKIP = ['activity_logs', 'deleted_log'];

/**
 * POST /api/admin/backups/:id/restore  { username, password }
 * Owner only. Takes a safety backup of the current data first, then makes every collection equal to
 * the backup: docs from the backup come back, docs created after it are marked deleted (their data,
 * incl. numbers, is kept so invoice / order numbers are never reused). All phones pull the result.
 */
async function restoreBackup(req, res, next) {
  try {
    const { username, password } = req.body || {};
    const owner = await verifyOwner(username, password);
    if (!owner) return res.status(403).json({ error: 'Owner username / password is wrong' });
    let id;
    try {
      id = new ObjectId(req.params.id);
    } catch {
      return res.status(400).json({ error: 'Invalid id' });
    }
    const files = await backup.listBackups();
    const f = files.find((x) => String(x.id) === String(id));
    if (!f) return res.status(404).json({ error: 'Backup not found' });

    // read the backup before the safety backup (that one may rotate old files out)
    const chunks = [];
    await new Promise((resolve, reject) => {
      backup.downloadStream(id).on('data', (c) => chunks.push(c)).on('error', reject).on('end', resolve);
    });
    const snapshot = JSON.parse(zlib.gunzipSync(Buffer.concat(chunks)).toString('utf8'));

    const safety = await backup.runBackup('before-restore');
    if (!safety) return res.status(409).json({ error: 'A backup is running – try again in a minute' });

    const db = getDb();
    const summary = {};
    for (const col of SYNC_COLLECTIONS) {
      if (RESTORE_SKIP.includes(col)) continue;
      const fromBackup = (snapshot.collections && snapshot.collections[col]) || [];
      const keep = new Set(fromBackup.map((d) => String(d._id)));
      const current = await db.collection(col).find({}, { projection: { data: 1, deleted: 1 } }).toArray();
      const changes = [];
      for (const d of fromBackup) {
        changes.push({ col, id: String(d._id), data: d.data || { id: String(d._id) }, deleted: d.deleted === true });
      }
      for (const d of current) {
        if (!keep.has(String(d._id)) && d.deleted !== true) {
          changes.push({ col, id: String(d._id), data: d.data || { id: String(d._id) }, deleted: true });
        }
      }
      for (let i = 0; i < changes.length; i += 2000) await applyChanges('restore', changes.slice(i, i + 2000));
      summary[col] = changes.length;
    }
    await applyChanges('restore', [
      {
        col: 'activity_logs',
        id: `restore-${Date.now()}`,
        data: {
          id: `restore-${Date.now()}`,
          userId: owner.data.id || String(owner._id),
          action: 'restored',
          entity: 'Backup',
          refId: String(id),
          details: `${f.name} (safety backup ${safety.name})`,
          time: new Date().toISOString(),
        },
      },
    ]);
    return res.json({ ok: true, restored: f.name, safetyBackup: safety.name, summary });
  } catch (e) {
    return next(e);
  }
}

module.exports = { stats, listBackups, runBackup, downloadBackup, restoreBackup };
