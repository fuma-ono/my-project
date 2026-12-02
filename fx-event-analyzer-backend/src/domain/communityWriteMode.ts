import { ApiError } from '../errors/ApiError.js';
import type { CommunityWriteOperation } from './communityRouteClasses.js';

/**
 * Kill switch (first_batch_task_cards.txt, "B5 のキルスイッチの仕様"; owner decision 2026-12-02).
 *
 * State lives in community_settings (key = 'write_mode'), not in memory. Only post.create, post.edit and
 * comment.create can be stopped; likes, saves, votes, reports, blocks, own deletes, withdrawal, reading and admin
 * operations are never stopped. COMMUNITY_WRITE_ENABLED=false forces paused_all (last resort when the DB is down).
 * If the setting cannot be read (error, timeout, missing row, invalid value) the three operations fail closed.
 */

export const WRITE_MODES = ['open', 'paused_posts', 'paused_comments', 'paused_all'] as const;
export type WriteMode = (typeof WRITE_MODES)[number];

/** Operations stopped by each mode (the only operations a mode may ever stop). */
export const STOPPED_OPERATIONS: Readonly<Record<WriteMode, readonly CommunityWriteOperation[]>> = {
  open: [],
  paused_posts: ['post.create', 'post.edit'],
  paused_comments: ['comment.create'],
  paused_all: ['post.create', 'post.edit', 'comment.create'],
};

/** Parses a stored value; null for anything that is not one of the four modes (-> fail-closed). */
export function parseWriteMode(value: unknown): WriteMode | null {
  return typeof value === 'string' && (WRITE_MODES as readonly string[]).includes(value) ? (value as WriteMode) : null;
}

export function isOperationStopped(mode: WriteMode, operation: CommunityWriteOperation): boolean {
  return STOPPED_OPERATIONS[mode].includes(operation);
}

/** Result of resolving the current mode. `unavailable` = the setting could not be trusted (fail closed). */
export type WriteModeResolution =
  | { kind: 'mode'; mode: WriteMode; source: 'env' | 'db' }
  | { kind: 'unavailable'; reason: 'READ_FAILED' | 'MISSING' | 'INVALID' };

export interface WriteModeResolverOptions {
  /** Reads the raw stored value: null = no row; throws on a DB error. */
  read: () => Promise<string | null>;
  /** false = COMMUNITY_WRITE_ENABLED is false: always paused_all, the DB is not read. */
  envEnabled: boolean;
  /** How long a successfully read value is reused (5 to 10 s in the spec). */
  ttlMs?: number;
  /** A read slower than this counts as a failure. */
  readTimeoutMs?: number;
  now?: () => number;
  onReadFailure?: (error: unknown) => void;
}

export const WRITE_MODE_CACHE_TTL_MS = 5_000;
export const WRITE_MODE_READ_TIMEOUT_MS = 2_000;

export interface WriteModeResolver {
  resolve(): Promise<WriteModeResolution>;
  /** Drops the cached value (called right after the admin changed the mode on this instance). */
  invalidate(): void;
}

/**
 * Cached resolver. Within the TTL the last good value is used; after the TTL the setting is read again, and a failed
 * read is NOT papered over with the stale value (fail closed). Concurrent callers share one in-flight read.
 */
export function createWriteModeResolver(options: WriteModeResolverOptions): WriteModeResolver {
  const ttlMs = options.ttlMs ?? WRITE_MODE_CACHE_TTL_MS;
  const timeoutMs = options.readTimeoutMs ?? WRITE_MODE_READ_TIMEOUT_MS;
  const now = options.now ?? Date.now;
  let cached: { resolution: WriteModeResolution; at: number } | null = null;
  let inflight: Promise<WriteModeResolution> | null = null;
  let generation = 0;

  async function load(): Promise<WriteModeResolution> {
    let raw: string | null;
    try {
      raw = await new Promise<string | null>((resolve, reject) => {
        const timer = setTimeout(() => reject(new Error('write_mode read timed out')), timeoutMs);
        options.read().then(
          (value) => {
            clearTimeout(timer);
            resolve(value);
          },
          (error: unknown) => {
            clearTimeout(timer);
            reject(error instanceof Error ? error : new Error('write_mode read failed'));
          },
        );
      });
    } catch (error) {
      options.onReadFailure?.(error);
      return { kind: 'unavailable', reason: 'READ_FAILED' };
    }
    if (raw === null) return { kind: 'unavailable', reason: 'MISSING' };
    const mode = parseWriteMode(raw);
    if (mode === null) return { kind: 'unavailable', reason: 'INVALID' };
    return { kind: 'mode', mode, source: 'db' };
  }

  return {
    async resolve() {
      if (!options.envEnabled) return { kind: 'mode', mode: 'paused_all', source: 'env' };
      if (cached !== null && now() - cached.at < ttlMs) return cached.resolution;
      if (inflight === null) {
        const startedGeneration = generation;
        const promise = load().then((resolution) => {
          // Only good values are cached; a failure is re-read on the next request. A result that raced an
          // invalidate() is returned to its callers but not cached.
          if (resolution.kind === 'mode' && startedGeneration === generation) {
            cached = { resolution, at: now() };
          }
          return resolution;
        });
        inflight = promise;
        void promise.then(
          () => {
            if (inflight === promise) inflight = null;
          },
          () => {
            if (inflight === promise) inflight = null;
          },
        );
      }
      return inflight;
    },
    invalidate() {
      generation += 1;
      cached = null;
      inflight = null;
    },
  };
}

/** Throws the 503 for a stopped / untrusted setting; returns normally when the operation may proceed. */
export function assertOperationAllowed(resolution: WriteModeResolution, operation: CommunityWriteOperation): void {
  if (resolution.kind === 'unavailable') {
    throw new ApiError('SERVICE_UNAVAILABLE', 'Posting and commenting are temporarily unavailable.', {
      reason: 'WRITE_MODE_UNAVAILABLE',
    });
  }
  if (isOperationStopped(resolution.mode, operation)) {
    throw new ApiError('SERVICE_UNAVAILABLE', 'Posting and commenting are currently not accepted.', {
      reason: 'WRITES_PAUSED',
      write_mode: resolution.mode,
    });
  }
}

/** What GET /community/me/access reports for the write mode. */
export function writeAccessFor(resolution: WriteModeResolution): {
  canPost: boolean;
  canComment: boolean;
  reason: 'WRITES_PAUSED' | 'WRITE_MODE_UNAVAILABLE' | null;
  writeMode: WriteMode | null;
} {
  if (resolution.kind === 'unavailable') {
    return { canPost: false, canComment: false, reason: 'WRITE_MODE_UNAVAILABLE', writeMode: null };
  }
  const canPost = !isOperationStopped(resolution.mode, 'post.create');
  const canComment = !isOperationStopped(resolution.mode, 'comment.create');
  return {
    canPost,
    canComment,
    reason: canPost && canComment ? null : 'WRITES_PAUSED',
    writeMode: resolution.mode,
  };
}
