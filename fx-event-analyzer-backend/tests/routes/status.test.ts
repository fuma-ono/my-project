import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, describe, expect, it } from 'vitest';
import { buildApp } from '../../src/app.js';
import { loadEnv } from '../../src/config/env.js';
import type { CheckResult } from '../../src/ingestion/dataQuality.js';
import { buildStatus, shortCommit, type StatusReader } from '../../src/ingestion/systemStatus.js';

const NOW = new Date('2026-12-22T06:00:00Z');
const chk = (code: string, severity: CheckResult['severity']): CheckResult => ({
  code,
  severity,
  message: `${code} message`,
  counts: {},
  items: ['SECRET_ITEM_NOT_EXPOSED'],
});
const runAt = (hoursAgo: number, checks: CheckResult[]) => ({
  completed_at: new Date(NOW.getTime() - hoursAgo * 3_600_000).toISOString(),
  details: { checks },
});

describe('buildStatus', () => {
  const successes = { 'ingest:policy-rates': '2026-12-22T01:00:00.000Z', 'ingest:fomc-schedule': null };

  it('ok: latest run all OK and recent', () => {
    const body = buildStatus({ now: NOW, run: runAt(1, [chk('A', 'OK')]), successes, commit: undefined });
    expect(body.status).toBe('ok');
    expect(body.data_quality.counts).toEqual({ OK: 1, WARN: 0, ERROR: 0 });
    expect(body.data_quality.issues).toEqual([]);
    expect(body.last_successful_ingest).toEqual({ 'ingest:policy-rates': '2026-12-22T01:00:00.000Z' });
    expect(body.version).toBeNull();
  });
  it('degraded on WARN, error on ERROR; lists only non-OK without items', () => {
    const warn = buildStatus({
      now: NOW,
      run: runAt(1, [chk('A', 'OK'), chk('B', 'WARN')]),
      successes,
      commit: undefined,
    });
    expect(warn.status).toBe('degraded');
    expect(warn.data_quality.issues).toEqual([{ code: 'B', severity: 'WARN', message: 'B message' }]);
    expect(JSON.stringify(warn)).not.toContain('SECRET_ITEM');
    const err = buildStatus({
      now: NOW,
      run: runAt(1, [chk('B', 'WARN'), chk('C', 'ERROR')]),
      successes,
      commit: undefined,
    });
    expect(err.status).toBe('error');
  });
  it('degraded when no run exists or the last run is older than 13 h', () => {
    expect(buildStatus({ now: NOW, run: null, successes, commit: undefined })).toMatchObject({
      status: 'degraded',
      reason: 'data_quality_not_run',
    });
    const stale = buildStatus({ now: NOW, run: runAt(14, [chk('A', 'OK')]), successes, commit: undefined });
    expect(stale).toMatchObject({ status: 'degraded', reason: 'data_quality_run_stale' });
    expect(buildStatus({ now: NOW, run: runAt(12.9, [chk('A', 'OK')]), successes, commit: undefined }).status).toBe(
      'ok',
    );
  });
  it('a run whose details are unreadable counts as not run', () => {
    const body = buildStatus({
      now: NOW,
      run: { completed_at: NOW.toISOString(), details: {} },
      successes,
      commit: undefined,
    });
    expect(body.reason).toBe('data_quality_not_run');
  });
  it('shortCommit exposes only a hex sha, shortened', () => {
    expect(shortCommit('6283ea4098a8aaaaaaaaaaaaaaaaaaaaaaaaaaaa')).toBe('6283ea4');
    expect(shortCommit('not a sha; secret')).toBeNull();
    expect(shortCommit(undefined)).toBeNull();
  });
});

describe('GET /status', () => {
  let app: FastifyInstance | undefined;
  afterEach(async () => {
    await app?.close();
    app = undefined;
  });

  function build(reader: StatusReader, clock: { t: Date }): FastifyInstance {
    return buildApp({
      env: loadEnv({ SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_SERVICE_ROLE_KEY: 'service-role-key' }),
      supabase: {} as SupabaseClient,
      statusReader: reader,
      statusNow: () => clock.t,
      commit: 'abcdef1234567890',
      logger: false,
    });
  }

  it('is public (no auth), returns the documented shape and caches for 30 s', async () => {
    let reads = 0;
    const clock = { t: NOW };
    app = build(
      {
        latestDataQualityRun: () => {
          reads += 1;
          return Promise.resolve(runAt(1, [chk('A', 'OK'), chk('B', 'WARN')]));
        },
        latestSuccessByJob: () => Promise.resolve({ 'ingest:policy-rates': '2026-12-22T01:00:00.000Z' }),
      },
      clock,
    );
    await app.ready();
    const res = await app.inject({ method: 'GET', url: '/status' });
    expect(res.statusCode).toBe(200);
    expect(res.headers['cache-control']).toBe('public, max-age=30');
    expect(res.json()).toEqual({
      status: 'degraded',
      checked_at: NOW.toISOString(),
      last_successful_ingest: { 'ingest:policy-rates': '2026-12-22T01:00:00.000Z' },
      data_quality: {
        ran_at: new Date(NOW.getTime() - 3_600_000).toISOString(),
        counts: { OK: 1, WARN: 1, ERROR: 0 },
        issues: [{ code: 'B', severity: 'WARN', message: 'B message' }],
      },
      version: 'abcdef1',
    });
    clock.t = new Date(NOW.getTime() + 29_000);
    await app.inject({ method: 'GET', url: '/status' });
    expect(reads).toBe(1);
    clock.t = new Date(NOW.getTime() + 31_000);
    const again = await app.inject({ method: 'GET', url: '/status' });
    expect(reads).toBe(2);
    expect(again.json<{ checked_at: string }>().checked_at).toBe(clock.t.toISOString());
  });

  it('never throws: a read failure answers status "error" without leaking the cause', async () => {
    app = build(
      {
        latestDataQualityRun: () => Promise.reject(new Error('connect ECONNREFUSED secret-host')),
        latestSuccessByJob: () => Promise.resolve({}),
      },
      { t: NOW },
    );
    await app.ready();
    const res = await app.inject({ method: 'GET', url: '/status' });
    expect(res.statusCode).toBe(200);
    expect(res.json()).toMatchObject({ status: 'error', reason: 'status_read_failed' });
    expect(res.body).not.toContain('secret-host');
  });

  it('leaves /health unchanged', async () => {
    app = build(
      { latestDataQualityRun: () => Promise.resolve(null), latestSuccessByJob: () => Promise.resolve({}) },
      { t: NOW },
    );
    await app.ready();
    const res = await app.inject({ method: 'GET', url: '/health' });
    expect(res.json()).toEqual({ status: 'ok' });
  });
});
