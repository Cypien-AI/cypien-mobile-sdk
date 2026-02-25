import 'dotenv/config';
import express from 'express';
import cors from 'cors';
import { parseApiKeyStore, buildAuthMiddleware } from './middleware/auth';
import { buildRateLimiter } from './middleware/rateLimit';
import eventsRouter from './routes/events';

// ── Config ─────────────────────────────────────────────────────────────────

const PORT          = parseInt(process.env.PORT ?? '3000', 10);
const RAW_KEYS      = process.env.CYPIEN_API_KEYS ?? '';
const RATE_MAX      = parseInt(process.env.RATE_LIMIT_MAX_REQUESTS ?? '120', 10);
const RATE_WINDOW   = parseInt(process.env.RATE_LIMIT_WINDOW_MS    ?? '60000', 10);

if (!RAW_KEYS) {
  console.error('FATAL: CYPIEN_API_KEYS env var is not set.');
  process.exit(1);
}

const apiKeyStore = parseApiKeyStore(RAW_KEYS);
console.log(`[boot] Loaded ${apiKeyStore.size} workspace key(s)`);

// ── App ────────────────────────────────────────────────────────────────────

const app = express();

// Limit body size — SDK batches are small, 5 MB is generous
app.use(express.json({ limit: '5mb' }));

// CORS — allow SDK clients (mobile apps call endpointURL directly)
app.use(cors({
  origin: '*',
  methods: ['POST', 'GET', 'OPTIONS'],
  allowedHeaders: ['Content-Type', 'X-Cypien-Api-Key'],
}));

// ── Health check (public) ──────────────────────────────────────────────────

app.get('/health', (_req, res) => {
  res.json({ status: 'ok', ts: Date.now() });
});

app.get('/version', (_req, res) => {
  res.json({ version: '1.0.0', sdk: 'cypien-event-collector' });
});

// ── Events route (authenticated + rate-limited) ───────────────────────────

app.use(
  '/v1/events',
  buildRateLimiter(RATE_MAX, RATE_WINDOW),
  buildAuthMiddleware(apiKeyStore),
  eventsRouter
);

// ── 404 catch-all ─────────────────────────────────────────────────────────

app.use((_req, res) => {
  res.status(404).json({ error: 'Not found' });
});

// ── Start ──────────────────────────────────────────────────────────────────

app.listen(PORT, () => {
  console.log(`[Cypien Event Collector] listening on :${PORT}`);
  console.log(`  POST /v1/events  — event ingestion`);
  console.log(`  GET  /health     — health check`);
});

export default app;
