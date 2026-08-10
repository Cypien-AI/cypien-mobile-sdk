import { Router, Request, Response } from 'express';
import type { CypienBatch } from '../types';

const router = Router();

// ── POST /v1/events ────────────────────────────────────────────────────────

router.post('/', (req: Request, res: Response): void => {
  const batch = req.body as CypienBatch;

  if (!Array.isArray(batch.events) || batch.events.length === 0) {
    res.status(400).json({ error: 'events array is required and must not be empty' });
    return;
  }

  if (batch.events.length > 500) {
    res.status(400).json({ error: 'Batch too large — max 500 events per request' });
    return;
  }

  console.log(
    `[events] workspace=${batch.workspace_id} ` +
    `events=${batch.events.length} ` +
    `device=${batch.device?.os ?? 'unknown'}`
  );

  // ── Persist (replace with real DB write in production) ───────────────────
  // Example: await db.events.insertMany(batch.events.map(e => ({ ...e, device: batch.device })));

  res.status(202).json({
    received: batch.events.length,
    timestamp: Date.now(),
  });
});

export default router;
