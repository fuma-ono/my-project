import type { FastifyInstance } from 'fastify';
import {
  buildStatus,
  errorStatus,
  STATUS_JOBS,
  type StatusBody,
  type StatusReader,
} from '../ingestion/systemStatus.js';

export const STATUS_CACHE_MS = 30_000;

export interface StatusRouteDeps {
  reader: StatusReader;
  /** RENDER_GIT_COMMIT (only a hex sha is ever exposed, shortened). */
  commit?: string | undefined;
  now?: (() => Date) | undefined;
}

/**
 * GET /status — public (no auth, no secrets, no ids), cached for 30 s in-process so that polling cannot load the DB
 * (the app has no per-route rate limiter; the cache is what bounds the cost). Never throws: a read failure
 * answers 200 with status "error" and reason "status_read_failed" (the cause goes to the log only).
 * /health is unchanged and remains the liveness probe.
 */
export function registerStatusRoutes(app: FastifyInstance, deps: StatusRouteDeps): void {
  const now = deps.now ?? (() => new Date());
  let cached: { at: number; body: StatusBody } | null = null;
  let inflight: Promise<StatusBody> | null = null;

  async function compute(): Promise<StatusBody> {
    try {
      const [run, successes] = await Promise.all([
        deps.reader.latestDataQualityRun(),
        deps.reader.latestSuccessByJob(STATUS_JOBS),
      ]);
      return buildStatus({ now: now(), run, successes, commit: deps.commit });
    } catch (error) {
      app.log.error(
        { event: 'status_read_failed', err: error instanceof Error ? error.message : 'error' },
        'status read failed',
      );
      return errorStatus(now(), deps.commit);
    }
  }

  app.get('/status', async (_request, reply) => {
    const t = now().getTime();
    if (!cached || t - cached.at >= STATUS_CACHE_MS || t < cached.at) {
      inflight ??= compute().finally(() => {
        inflight = null;
      });
      cached = { at: t, body: await inflight };
    }
    return reply.header('Cache-Control', 'public, max-age=30').send(cached.body);
  });
}
