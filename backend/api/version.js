export default async function handler(req, res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type');
  res.setHeader('Cache-Control', 'public, max-age=60');

  if (req.method === 'OPTIONS') {
    return res.status(204).end();
  }

  return res.status(200).json({
    ok: true,
    service: 'anchor-cloud-backend',
    version: '1.0.0',
    versionCode: 1,
    apkUrl: '',
    notes: 'Anchor v1.0.0 with Cloud Sync (MacBook <-> Android) and SmarterPhone OS.',
    updatedAt: '2026-12-07T00:00:00.000Z',
  });
}
