export default async function handler(req, res) {
  if (req.method === 'OPTIONS') {
    return res.status(204).end();
  }
  return res.status(200).json({
    ok: true,
    service: 'anchor-cloud-backend',
    blobConfigured: Boolean(process.env.BLOB_READ_WRITE_TOKEN || process.env.BLOB_STORE_ID),
    timestamp: new Date().toISOString(),
  });
}
