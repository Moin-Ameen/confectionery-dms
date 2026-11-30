const { GridFSBucket } = require('mongodb');

const { getDb } = require('../config/db');

const ID_RE = /^[A-Za-z0-9-]{8,64}$/;

function bucket() {
  return new GridFSBucket(getDb(), { bucketName: 'images' });
}

/** PUT /api/files/:id  (raw image bytes) – product photos. Re-upload replaces the old file. */
async function put(req, res, next) {
  try {
    const { id } = req.params;
    if (!ID_RE.test(id)) return res.status(400).json({ error: 'Invalid id' });
    const body = req.body;
    if (!Buffer.isBuffer(body) || body.length === 0) return res.status(400).json({ error: 'Empty file' });
    const b = bucket();
    const old = await b.find({ filename: id }).toArray();
    await new Promise((resolve, reject) => {
      const up = b.openUploadStream(id, { metadata: { contentType: req.headers['content-type'] || 'image/jpeg' } });
      up.on('error', reject);
      up.on('finish', resolve);
      up.end(body);
    });
    for (const f of old) await b.delete(f._id);
    return res.json({ ok: true, id, size: body.length });
  } catch (e) {
    return next(e);
  }
}

/** GET /api/files/:id */
async function get(req, res, next) {
  try {
    const { id } = req.params;
    if (!ID_RE.test(id)) return res.status(400).json({ error: 'Invalid id' });
    const files = await bucket().find({ filename: id }).sort({ uploadDate: -1 }).limit(1).toArray();
    if (!files.length) return res.status(404).json({ error: 'Not found' });
    const f = files[0];
    res.setHeader('Content-Type', f.metadata?.contentType || 'image/jpeg');
    res.setHeader('Content-Length', String(f.length));
    res.setHeader('Cache-Control', 'private, max-age=31536000, no-transform');
    return bucket().openDownloadStream(f._id).on('error', next).pipe(res);
  } catch (e) {
    return next(e);
  }
}

module.exports = { put, get };
