import crypto from 'node:crypto';
import { get, list, put } from '@vercel/blob';
import { Redis } from '@upstash/redis';

// Sync keys shorter than this are refused. The key is the only thing that
// protects a workspace, so it must be long and random.
const MIN_SYNC_KEY_LENGTH = 16;

// SHA-256 of keys that were published (the old built-in app default).
// They are refused so nobody can read or overwrite a workspace with them.
const BLOCKED_SYNC_KEY_HASHES = new Set([
  'b0f25f00b1775c9e7062575fb568256bc376e80f5c484bc3df00e3d1ba4c8240',
]);

// Collections a device can delete records from.
const DELETABLE = ['tasks', 'placements', 'progressDimensions', 'progressValues'];

const memoryStore = globalThis.__anchorMemoryStore || new Map();
globalThis.__anchorMemoryStore = memoryStore;

function getRedisClient() {
  const url = process.env.KV_REST_API_URL || process.env.UPSTASH_REDIS_REST_URL;
  const token = process.env.KV_REST_API_TOKEN || process.env.UPSTASH_REDIS_REST_TOKEN;
  if (!url || !token) return null;
  return new Redis({ url, token });
}

function deriveKeys(syncKey) {
  const hash = crypto.createHash('sha256').update(syncKey).digest('hex');
  const aesKey = crypto.createHash('sha256').update(`anchor-vault:${syncKey}`).digest();
  return {
    hash,
    aesKey,
    redisKey: `anchor:workspace:${hash}`,
    blobPath: `workspaces/${hash}.enc.json`,
  };
}

function encryptPayload(obj, aesKey) {
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv('aes-256-gcm', aesKey, iv);
  const plaintext = Buffer.from(JSON.stringify(obj), 'utf8');
  const ciphertext = Buffer.concat([cipher.update(plaintext), cipher.final()]);
  const tag = cipher.getAuthTag();
  return JSON.stringify({
    v: 1,
    iv: iv.toString('base64'),
    tag: tag.toString('base64'),
    data: ciphertext.toString('base64'),
  });
}

function decryptPayload(rawJson, aesKey) {
  const envelope = typeof rawJson === 'string' ? JSON.parse(rawJson) : rawJson;
  if (!envelope || !envelope.iv || !envelope.tag || !envelope.data) {
    return null;
  }
  const decipher = crypto.createDecipheriv(
    'aes-256-gcm',
    aesKey,
    Buffer.from(envelope.iv, 'base64'),
  );
  decipher.setAuthTag(Buffer.from(envelope.tag, 'base64'));
  const decrypted = Buffer.concat([
    decipher.update(Buffer.from(envelope.data, 'base64')),
    decipher.final(),
  ]);
  return JSON.parse(decrypted.toString('utf8'));
}

function hasBlobStore() {
  return Boolean(process.env.BLOB_READ_WRITE_TOKEN || process.env.BLOB_STORE_ID);
}

function activeStorageName(redis) {
  if (redis) return 'upstash-redis';
  if (hasBlobStore()) return 'vercel-blob';
  return 'memory-fallback';
}

async function loadWorkspace(redisKey, blobPath, aesKey, redis) {
  if (redis) {
    const raw = await redis.get(redisKey);
    return raw ? decryptPayload(raw, aesKey) : null;
  }
  if (hasBlobStore()) {
    try {
      const found = await list({ prefix: blobPath, limit: 1 });
      const blob = found.blobs.find((b) => b.pathname === blobPath);
      if (!blob) return null;
      const result = await get(blob.url, { access: 'private' });
      if (!result || !result.stream) return null;
      const text = await new Response(result.stream).text();
      return decryptPayload(text, aesKey);
    } catch (e) {
      console.error('Blob read fallback:', e?.message || e);
    }
  }
  const raw = memoryStore.get(blobPath);
  return raw ? decryptPayload(raw, aesKey) : null;
}

async function saveWorkspace(redisKey, blobPath, state, aesKey, redis) {
  const encrypted = encryptPayload(state, aesKey);
  if (redis) {
    await redis.set(redisKey, encrypted);
    return 'upstash-redis';
  }
  if (hasBlobStore()) {
    await put(blobPath, encrypted, {
      access: 'private',
      contentType: 'application/json',
      addRandomSuffix: false,
      allowOverwrite: true,
    });
    return 'vercel-blob';
  }
  memoryStore.set(blobPath, encrypted);
  return 'memory-fallback';
}

function mergeById(existingList = [], incomingList = [], idField = 'id') {
  const map = new Map();
  for (const item of existingList) {
    if (item && item[idField] != null) map.set(String(item[idField]), item);
  }
  for (const item of incomingList) {
    if (!item || item[idField] == null) continue;
    const key = String(item[idField]);
    const prev = map.get(key);
    if (!prev) {
      map.set(key, item);
      continue;
    }
    const prevTs = Number(prev.updatedAtMs || 0);
    const nextTs = Number(item.updatedAtMs || 0);
    map.set(key, nextTs >= prevTs ? { ...prev, ...item } : { ...item, ...prev });
  }
  return Array.from(map.values());
}

function mergeJournal(existingList = [], incomingList = []) {
  const map = new Map();
  for (const item of existingList) {
    const k = String(item?.dateKey || item?.id || '');
    if (k) map.set(k, item);
  }
  for (const item of incomingList) {
    const k = String(item?.dateKey || item?.id || '');
    if (!k) continue;
    const prev = map.get(k);
    if (!prev) {
      map.set(k, item);
      continue;
    }
    const prevTs = Number(prev.updatedAtMs || 0);
    const nextTs = Number(item.updatedAtMs || 0);
    if (prevTs !== nextTs) {
      // One copy is newer: its values win, and it can also clear a note.
      const [older, newer] = nextTs > prevTs ? [prev, item] : [item, prev];
      const filled = Object.fromEntries(
        Object.entries(newer).filter(([, v]) => v !== null && v !== undefined),
      );
      map.set(k, {
        ...older,
        ...filled,
        tasksCompleted: Math.max(Number(prev.tasksCompleted || 0), Number(item.tasksCompleted || 0)),
      });
      continue;
    }
    map.set(k, {
      ...prev,
      ...item,
      sleepRating: item.sleepRating ?? prev.sleepRating ?? null,
      energyRating: item.energyRating ?? prev.energyRating ?? null,
      focusRating: item.focusRating ?? prev.focusRating ?? null,
      moodRating: item.moodRating ?? prev.moodRating ?? null,
      reflection:
        (item.reflection && item.reflection.length >= (prev.reflection || '').length)
          ? item.reflection
          : (prev.reflection ?? item.reflection),
      moodNote:
        (item.moodNote && item.moodNote.length >= (prev.moodNote || '').length)
          ? item.moodNote
          : (prev.moodNote ?? item.moodNote),
      dailyIntention: item.dailyIntention || prev.dailyIntention || null,
      endOfDayNote: item.endOfDayNote || prev.endOfDayNote || null,
      tasksCompleted: Math.max(Number(prev.tasksCompleted || 0), Number(item.tasksCompleted || 0)),
    });
  }
  return Array.from(map.values());
}

// Keeps the latest time each record was deleted.
export function mergeDeletions(prev = {}, next = {}) {
  const merged = {};
  for (const name of DELETABLE) {
    const ids = { ...(prev[name] || {}) };
    for (const [id, at] of Object.entries(next[name] || {})) {
      ids[id] = Math.max(Number(ids[id] || 0), Number(at) || 0);
    }
    merged[name] = ids;
  }
  return merged;
}

// Drops deleted records. A record changed after it was deleted survives, and its
// deletion is forgotten.
export function applyDeletions(items, deletedIds) {
  return items.filter((item) => {
    const id = String(item.id);
    if (!Object.hasOwn(deletedIds, id)) return true;
    if (Number(item.updatedAtMs || 0) <= deletedIds[id]) return false;
    delete deletedIds[id];
    return true;
  });
}

function mergeApiConfig(prev = {}, next = {}) {
  const prevTs = Number(prev.updatedAtMs || 0);
  const nextTs = Number(next.updatedAtMs || 0);
  const newer = nextTs >= prevTs ? next : prev;
  const older = nextTs >= prevTs ? prev : next;
  const keys = [
    'todoistApiToken',
    'geminiApiKey',
    'geminiModel',
    'weatherCity',
    'weatherLat',
    'weatherLon',
    'newsCategory',
    'independenceLabel',
    'independenceDate',
    'independenceStartDate',
    'distractionLimitMinutes',
    'userName',
    'whatsappDigestEnabled',
    'ollamaUrl',
    'ollamaModel',
    'aiMode',
    'mcpExternalUrl',
    'appUpdateManifestUrl',
  ];
  const merged = { ...older, ...newer };
  for (const k of keys) {
    const nVal = newer[k];
    const oVal = older[k];
    const isEmpty = nVal === undefined || nVal === null || nVal === '';
    if (isEmpty && oVal !== undefined && oVal !== null && oVal !== '') {
      merged[k] = oVal;
    }
  }
  merged.updatedAtMs = Math.max(prevTs, nextTs);
  return merged;
}

export function mergeWorkspace(prev, incoming, body) {
  const base = prev || {
    apiConfig: {},
    tasks: [],
    journal: [],
    progressDimensions: [],
    progressValues: [],
    placements: [],
    focusGuard: {},
    smarterPhone: {},
    phoneStats: {},
    devices: [],
  };

  const mergedDevices = mergeById(
    base.devices || [],
    body.deviceId
      ? [
          {
            id: body.deviceId,
            name: body.deviceName || body.deviceId,
            platform: body.platform || 'unknown',
            lastSeenIso: new Date().toISOString(),
            updatedAtMs: Date.now(),
          },
        ]
      : [],
    'id',
  );

  const prevFgTs = Number(base.focusGuard?.updatedAtMs || 0);
  const nextFgTs = Number(incoming.focusGuard?.updatedAtMs || 0);
  const mergedFocusGuard =
    nextFgTs >= prevFgTs
      ? { ...(base.focusGuard || {}), ...(incoming.focusGuard || {}) }
      : { ...(incoming.focusGuard || {}), ...(base.focusGuard || {}) };

  const prevSpTs = Number(base.smarterPhone?.updatedAtMs || 0);
  const nextSpTs = Number(incoming.smarterPhone?.updatedAtMs || 0);
  const mergedSmarterPhone =
    nextSpTs >= prevSpTs
      ? { ...(base.smarterPhone || {}), ...(incoming.smarterPhone || {}) }
      : { ...(incoming.smarterPhone || {}), ...(base.smarterPhone || {}) };

  const prevPhoneTs = Number(base.phoneStats?.updatedAtMs || 0);
  const nextPhoneTs = Number(incoming.phoneStats?.updatedAtMs || 0);
  const mergedPhoneStats =
    nextPhoneTs >= prevPhoneTs && incoming.phoneStats
      ? { ...(base.phoneStats || {}), ...(incoming.phoneStats || {}) }
      : (base.phoneStats || incoming.phoneStats || {});

  const deletions = mergeDeletions(base.deletions, incoming.deletions);
  const kept = (name) =>
    applyDeletions(mergeById(base[name], incoming[name], 'id'), deletions[name]);

  return {
    apiConfig: mergeApiConfig(base.apiConfig, incoming.apiConfig),
    tasks: kept('tasks'),
    journal: mergeJournal(base.journal, incoming.journal),
    progressDimensions: kept('progressDimensions'),
    progressValues: kept('progressValues'),
    placements: kept('placements'),
    deletions,
    focusGuard: mergedFocusGuard,
    smarterPhone: mergedSmarterPhone,
    phoneStats: mergedPhoneStats,
    devices: mergedDevices,
    updatedAtIso: new Date().toISOString(),
  };
}

export default async function handler(req, res) {
  if (req.method === 'OPTIONS') {
    return res.status(204).end();
  }

  // Header only: a key in the URL can end up in logs and browser history.
  const syncKey = String(req.headers['x-anchor-sync-key'] || '').trim();
  if (syncKey.length < MIN_SYNC_KEY_LENGTH) {
    return res.status(401).json({
      ok: false,
      error: `Missing or short x-anchor-sync-key header (minimum ${MIN_SYNC_KEY_LENGTH} characters)`,
    });
  }
  const keyHash = crypto.createHash('sha256').update(syncKey).digest('hex');
  if (BLOCKED_SYNC_KEY_HASHES.has(keyHash)) {
    return res.status(401).json({
      ok: false,
      error: 'This sync key was published and is no longer accepted. Generate a new key in the app.',
    });
  }

  const redis = getRedisClient();
  const { aesKey, redisKey, blobPath } = deriveKeys(syncKey);

  try {
    const existing = await loadWorkspace(redisKey, blobPath, aesKey, redis);
    if (req.method === 'GET') {
      return res.status(200).json({
        ok: true,
        storage: activeStorageName(redis),
        workspace: existing || null,
        serverTimestamp: new Date().toISOString(),
      });
    }

    if (req.method === 'POST') {
      const body = typeof req.body === 'string' ? JSON.parse(req.body || '{}') : (req.body || {});
      const incoming = body.payload || body;
      const merged = mergeWorkspace(existing, incoming, body);
      const storageBackend = await saveWorkspace(redisKey, blobPath, merged, aesKey, redis);
      return res.status(200).json({
        ok: true,
        storage: storageBackend,
        workspace: merged,
        serverTimestamp: new Date().toISOString(),
      });
    }

    return res.status(405).json({ ok: false, error: 'Method not allowed' });
  } catch (err) {
    console.error('Sync endpoint error:', err);
    return res.status(500).json({
      ok: false,
      error: err?.message || 'Internal server error',
    });
  }
}
