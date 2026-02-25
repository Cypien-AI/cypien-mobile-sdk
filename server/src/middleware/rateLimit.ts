import { Request, Response, NextFunction } from 'express';

interface Bucket {
  count: number;
  resetAt: number;
}

/**
 * In-memory sliding-window rate limiter keyed by API key.
 * For production, replace with Redis to support multiple instances.
 */
export function buildRateLimiter(maxRequests: number, windowMs: number) {
  const buckets = new Map<string, Bucket>();

  // Cleanup stale buckets every minute to prevent memory leak
  setInterval(() => {
    const now = Date.now();
    for (const [key, bucket] of buckets) {
      if (bucket.resetAt < now) buckets.delete(key);
    }
  }, 60_000);

  return (req: Request, res: Response, next: NextFunction): void => {
    const key = (req.headers['x-cypien-api-key'] as string) ?? req.ip ?? 'unknown';
    const now = Date.now();

    let bucket = buckets.get(key);
    if (!bucket || bucket.resetAt < now) {
      bucket = { count: 0, resetAt: now + windowMs };
      buckets.set(key, bucket);
    }

    bucket.count += 1;

    res.setHeader('X-RateLimit-Limit',     maxRequests);
    res.setHeader('X-RateLimit-Remaining', Math.max(0, maxRequests - bucket.count));
    res.setHeader('X-RateLimit-Reset',     Math.ceil(bucket.resetAt / 1000));

    if (bucket.count > maxRequests) {
      res.status(429).json({ error: 'Rate limit exceeded' });
      return;
    }

    next();
  };
}
