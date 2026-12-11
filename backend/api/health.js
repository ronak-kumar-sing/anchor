export default async function handler(req, res) {
  if (req.method === 'OPTIONS') {
    return res.status(204).end();
  }
  const redisConfigured = Boolean(
    (process.env.KV_REST_API_URL && process.env.KV_REST_API_TOKEN) ||
      (process.env.UPSTASH_REDIS_REST_URL && process.env.UPSTASH_REDIS_REST_TOKEN),
  );
  const blobConfigured = Boolean(process.env.BLOB_READ_WRITE_TOKEN || process.env.BLOB_STORE_ID);
  return res.status(200).json({
    ok: true,
    service: 'anchor-cloud-backend',
    storage: redisConfigured ? 'upstash-redis' : blobConfigured ? 'vercel-blob' : 'memory-fallback',
    redisConfigured,
    blobConfigured,
    timestamp: new Date().toISOString(),
  });
}
