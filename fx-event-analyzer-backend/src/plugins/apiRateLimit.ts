import type { FastifyInstance } from 'fastify';
import { API_RATE_LIMIT_WINDOW_MS } from '../config/apiRateLimit.js';
import { ApiError } from '../errors/ApiError.js';

/** Paths that are never limited (also outside /api/v1 today; kept explicit so a future move cannot start limiting them). */
const EXEMPT_PATHS = new Set(['/health', '/status']);

/**
 * Per-user (fallback: IP) sliding-window limit for authenticated /api/v1 routes. In process memory (one Render instance).
 * Register AFTER the auth hook so request.user is set and unauthenticated calls are already 401. Over the limit: 429
 * RATE_LIMITED in the standard error shape plus a Retry-After header (seconds). Rejected requests are not counted, so a
 * client that backs off per Retry-After recovers exactly when its oldest hit leaves the window.
 */
export function registerApiRateLimit(
  app: FastifyInstance,
  options: { limit: number; windowMs?: number; now?: () => number },
): void {
  const { limit } = options;
  if (limit <= 0) return;
  const windowMs = options.windowMs ?? API_RATE_LIMIT_WINDOW_MS;
  const now = options.now ?? Date.now;
  const hits = new Map<string, number[]>();
  let lastSweep = now();

  app.addHook('onRequest', (request, reply, done) => {
    const path = request.url.split('?')[0] ?? '';
    if (EXEMPT_PATHS.has(path) || request.method === 'OPTIONS') return done();
    const key = request.user?.id !== undefined ? `u:${request.user.id}` : `ip:${request.ip}`;
    const t = now();
    if (t - lastSweep > windowMs) {
      lastSweep = t;
      for (const [k, list] of hits) {
        if (list.length === 0 || t - (list[list.length - 1] ?? 0) >= windowMs) hits.delete(k);
      }
    }
    const recent = (hits.get(key) ?? []).filter((time) => t - time < windowMs);
    if (recent.length >= limit) {
      hits.set(key, recent);
      const retryAfter = Math.max(1, Math.ceil(((recent[0] ?? t) + windowMs - t) / 1000));
      void reply.header('Retry-After', String(retryAfter));
      request.log.warn({ event: 'api_rate_limited', retry_after: retryAfter }, 'api rate limit');
      return done(
        new ApiError('RATE_LIMITED', 'Too many requests. Please try again later.', { reason: 'API_RATE_LIMIT' }),
      );
    }
    recent.push(t);
    hits.set(key, recent);
    done();
  });
}
