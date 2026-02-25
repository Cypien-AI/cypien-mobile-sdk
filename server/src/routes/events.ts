import { Router, Request, Response } from 'express';
import type { CypienBatch, CypienEvent } from '../types';

const router = Router();

// ── GA4 Measurement Protocol forwarder (optional) ──────────────────────────

const GA4_URL = 'https://www.google-analytics.com/mp/collect';

/** Map Cypien event fields to GA4 Measurement Protocol shape */
function toGA4Event(ev: CypienEvent): Record<string, unknown> {
  const { event, timestamp, workspace_id, user_id, session_id,
          session_number, engagement_time_msec, ...params } = ev;
  return {
    name: event,
    params: {
      ...params,
      session_id,
      session_number,
      engagement_time_msec: engagement_time_msec ?? 0,
    },
  };
}

async function forwardToGA4(batch: CypienBatch): Promise<void> {
  const measurementId = process.env.GA4_MEASUREMENT_ID;
  const apiSecret     = process.env.GA4_API_SECRET;
  if (!measurementId || !apiSecret) return;   // GA4 forwarding disabled

  // GA4 Measurement Protocol accepts max 25 events per request
  const chunks: CypienEvent[][] = [];
  for (let i = 0; i < batch.events.length; i += 25) {
    chunks.push(batch.events.slice(i, i + 25));
  }

  for (const chunk of chunks) {
    const body = {
      client_id:  batch.events[0]?.user_id ?? 'unknown',
      timestamp_micros: batch.sent_at * 1000,
      events: chunk.map(toGA4Event),
    };

    try {
      await fetch(
        `${GA4_URL}?measurement_id=${measurementId}&api_secret=${apiSecret}`,
        {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(body),
        }
      );
    } catch (err) {
      console.error('[GA4] Forward error:', err);
    }
  }
}

// ── POST /v1/events ────────────────────────────────────────────────────────

router.post('/', async (req: Request, res: Response): Promise<void> => {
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

  // ── Forward to GA4 (fire-and-forget, does not block response) ────────────
  forwardToGA4(batch).catch(console.error);

  res.status(202).json({
    received: batch.events.length,
    timestamp: Date.now(),
  });
});

export default router;
