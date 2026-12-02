import { describe, expect, it, vi } from 'vitest';
import { parseCommunityWriteEnabled } from '../../src/config/communityWrite.js';
import {
  assertOperationAllowed,
  createWriteModeResolver,
  isOperationStopped,
  parseWriteMode,
  STOPPED_OPERATIONS,
  WRITE_MODES,
  writeAccessFor,
  type WriteModeResolution,
} from '../../src/domain/communityWriteMode.js';
import { ApiError } from '../../src/errors/ApiError.js';

describe('parseWriteMode', () => {
  it('accepts the four modes and nothing else', () => {
    for (const mode of WRITE_MODES) expect(parseWriteMode(mode)).toBe(mode);
    for (const bad of ['', 'OPEN', 'paused', 'closed', ' open', null, undefined, 1, {}]) {
      expect(parseWriteMode(bad)).toBeNull();
    }
  });
});

describe('operation table (only post.create / post.edit / comment.create can ever be stopped)', () => {
  it('maps modes to operations as specified', () => {
    expect(STOPPED_OPERATIONS.open).toEqual([]);
    expect([...STOPPED_OPERATIONS.paused_posts].sort()).toEqual(['post.create', 'post.edit']);
    expect(STOPPED_OPERATIONS.paused_comments).toEqual(['comment.create']);
    expect([...STOPPED_OPERATIONS.paused_all].sort()).toEqual(['comment.create', 'post.create', 'post.edit']);
    expect(isOperationStopped('paused_comments', 'post.create')).toBe(false);
    expect(isOperationStopped('paused_posts', 'comment.create')).toBe(false);
  });
});

describe('assertOperationAllowed', () => {
  const mode = (m: (typeof WRITE_MODES)[number]): WriteModeResolution => ({ kind: 'mode', mode: m, source: 'db' });

  it('passes when the operation is not stopped', () => {
    expect(() => assertOperationAllowed(mode('open'), 'post.create')).not.toThrow();
    expect(() => assertOperationAllowed(mode('paused_posts'), 'comment.create')).not.toThrow();
  });

  it('503 SERVICE_UNAVAILABLE with reason WRITES_PAUSED and the mode (no Retry-After promise)', () => {
    try {
      assertOperationAllowed(mode('paused_all'), 'post.edit');
      expect.unreachable();
    } catch (error) {
      expect(error).toBeInstanceOf(ApiError);
      const apiError = error as ApiError;
      expect(apiError.code).toBe('SERVICE_UNAVAILABLE');
      expect(apiError.statusCode).toBe(503);
      expect(apiError.details).toEqual({ reason: 'WRITES_PAUSED', write_mode: 'paused_all' });
    }
  });

  it('an untrusted setting is 503 WRITE_MODE_UNAVAILABLE for every operation (fail closed)', () => {
    for (const operation of ['post.create', 'post.edit', 'comment.create'] as const) {
      try {
        assertOperationAllowed({ kind: 'unavailable', reason: 'READ_FAILED' }, operation);
        expect.unreachable();
      } catch (error) {
        expect((error as ApiError).details).toEqual({ reason: 'WRITE_MODE_UNAVAILABLE' });
      }
    }
  });
});

describe('writeAccessFor (GET /community/me/access)', () => {
  it('reports can_post / can_comment, the reason and the mode', () => {
    expect(writeAccessFor({ kind: 'mode', mode: 'open', source: 'db' })).toEqual({
      canPost: true,
      canComment: true,
      reason: null,
      writeMode: 'open',
    });
    expect(writeAccessFor({ kind: 'mode', mode: 'paused_posts', source: 'db' })).toEqual({
      canPost: false,
      canComment: true,
      reason: 'WRITES_PAUSED',
      writeMode: 'paused_posts',
    });
    expect(writeAccessFor({ kind: 'mode', mode: 'paused_all', source: 'env' }).canComment).toBe(false);
    expect(writeAccessFor({ kind: 'unavailable', reason: 'MISSING' })).toEqual({
      canPost: false,
      canComment: false,
      reason: 'WRITE_MODE_UNAVAILABLE',
      writeMode: null,
    });
  });
});

describe('createWriteModeResolver', () => {
  function clock() {
    let t = 1_000;
    return { now: () => t, advance: (ms: number) => (t += ms) };
  }

  it('reads the DB value and caches it for the TTL (one read for many requests)', async () => {
    const read = vi.fn(() => Promise.resolve('paused_all'));
    const c = clock();
    const resolver = createWriteModeResolver({ read, envEnabled: true, ttlMs: 5_000, now: c.now });
    expect(await resolver.resolve()).toEqual({ kind: 'mode', mode: 'paused_all', source: 'db' });
    c.advance(4_999);
    await resolver.resolve();
    expect(read).toHaveBeenCalledTimes(1);
    c.advance(2);
    await resolver.resolve();
    expect(read).toHaveBeenCalledTimes(2);
  });

  it('a change is visible within the TTL after invalidate() (K-8: resume takes effect at once on this instance)', async () => {
    let stored = 'paused_all';
    const read = vi.fn(() => Promise.resolve(stored));
    const resolver = createWriteModeResolver({ read, envEnabled: true, ttlMs: 5_000, now: clock().now });
    expect(await resolver.resolve()).toMatchObject({ mode: 'paused_all' });
    stored = 'open';
    expect(await resolver.resolve()).toMatchObject({ mode: 'paused_all' }); // still cached
    resolver.invalidate();
    expect(await resolver.resolve()).toMatchObject({ mode: 'open' });
  });

  it('fails closed on a read error, a missing row and an invalid value', async () => {
    const onReadFailure = vi.fn();
    const failing = createWriteModeResolver({
      read: () => Promise.reject(new Error('db down')),
      envEnabled: true,
      onReadFailure,
    });
    expect(await failing.resolve()).toEqual({ kind: 'unavailable', reason: 'READ_FAILED' });
    expect(onReadFailure).toHaveBeenCalledTimes(1);

    const missing = createWriteModeResolver({ read: () => Promise.resolve(null), envEnabled: true });
    expect(await missing.resolve()).toEqual({ kind: 'unavailable', reason: 'MISSING' });

    const invalid = createWriteModeResolver({ read: () => Promise.resolve('banana'), envEnabled: true });
    expect(await invalid.resolve()).toEqual({ kind: 'unavailable', reason: 'INVALID' });
  });

  it('a read that times out is a failure', async () => {
    const resolver = createWriteModeResolver({
      read: () => new Promise<string | null>(() => undefined),
      envEnabled: true,
      readTimeoutMs: 10,
    });
    expect(await resolver.resolve()).toEqual({ kind: 'unavailable', reason: 'READ_FAILED' });
  });

  it('after the TTL a failing read is NOT covered by the stale value, and a failure is never cached', async () => {
    const c = clock();
    let fail = false;
    const read = vi.fn(() => (fail ? Promise.reject(new Error('db down')) : Promise.resolve('open')));
    const resolver = createWriteModeResolver({ read, envEnabled: true, ttlMs: 5_000, now: c.now });
    expect(await resolver.resolve()).toMatchObject({ mode: 'open' });
    fail = true;
    c.advance(5_000);
    expect(await resolver.resolve()).toEqual({ kind: 'unavailable', reason: 'READ_FAILED' });
    fail = false;
    expect(await resolver.resolve()).toMatchObject({ mode: 'open' }); // recovered on the very next request
  });

  it('COMMUNITY_WRITE_ENABLED=false forces paused_all and does not touch the DB (K-7)', async () => {
    const read = vi.fn(() => Promise.resolve('open'));
    const resolver = createWriteModeResolver({ read, envEnabled: false });
    expect(await resolver.resolve()).toEqual({ kind: 'mode', mode: 'paused_all', source: 'env' });
    expect(read).not.toHaveBeenCalled();
  });

  it('concurrent callers share one read', async () => {
    const read = vi.fn(() => new Promise<string>((resolve) => setTimeout(() => resolve('open'), 5)));
    const resolver = createWriteModeResolver({ read, envEnabled: true });
    await Promise.all([resolver.resolve(), resolver.resolve(), resolver.resolve()]);
    expect(read).toHaveBeenCalledTimes(1);
  });
});

describe('parseCommunityWriteEnabled', () => {
  it('only unset / empty / true-ish values keep writes enabled; everything else stops (fail closed)', () => {
    for (const on of [undefined, '', 'true', 'TRUE', ' 1 ', 'on', 'yes'])
      expect(parseCommunityWriteEnabled(on)).toBe(true);
    for (const off of ['false', 'FALSE', '0', 'off', 'no', 'flase', 'ture']) {
      expect(parseCommunityWriteEnabled(off)).toBe(false);
    }
  });
});
