import { Request, Response, NextFunction } from 'express';
import type { ApiKeyStore, CypienBatch } from '../types';

/**
 * Validates the X-Cypien-Api-Key header against the in-memory key store.
 * Also cross-checks workspace_id in the body to prevent key reuse across workspaces.
 */
export function buildAuthMiddleware(store: ApiKeyStore) {
  return (req: Request, res: Response, next: NextFunction): void => {
    const headerKey = req.headers['x-cypien-api-key'] as string | undefined;
    if (!headerKey) {
      res.status(401).json({ error: 'Missing X-Cypien-Api-Key header' });
      return;
    }

    const body = req.body as Partial<CypienBatch>;
    const workspaceId = body?.workspace_id;
    if (!workspaceId) {
      res.status(400).json({ error: 'Missing workspace_id in request body' });
      return;
    }

    const expectedKey = store.get(workspaceId);
    if (!expectedKey || expectedKey !== headerKey) {
      res.status(403).json({ error: 'Invalid API key for workspace' });
      return;
    }

    next();
  };
}

/** Parse CYPIEN_API_KEYS="ws1:ak1,ws2:ak2" into a Map */
export function parseApiKeyStore(raw: string): ApiKeyStore {
  const store: ApiKeyStore = new Map();
  for (const pair of raw.split(',')) {
    const [wsId, apiKey] = pair.trim().split(':');
    if (wsId && apiKey) store.set(wsId.trim(), apiKey.trim());
  }
  return store;
}
