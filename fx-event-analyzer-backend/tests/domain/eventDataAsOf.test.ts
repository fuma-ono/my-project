import { describe, expect, it, vi } from 'vitest';
import {
  createEventDataAsOfProvider,
  EVENT_DATA_AS_OF_TTL_MS,
  EVENT_SCHEDULE_JOBS,
} from '../../src/domain/eventDataAsOf.js';

const NOW = new Date('2026-12-22T12:00:00.000Z');
const hoursAgo = (h: number, base: Date = NOW) => new Date(base.getTime() - h * 3_600_000).toISOString();
const log = () => ({ warn: vi.fn() });

describe('createEventDataAsOfProvider', () => {
  it('uses the oldest latest-SUCCESS among the schedule jobs; fresh within 13h', async () => {
    const latestSuccessAt = vi.fn((job: string) =>
      Promise.resolve(job === 'ingest:fomc-schedule' ? hoursAgo(10) : hoursAgo(1)),
    );
    const r = await createEventDataAsOfProvider({ latestSuccessAt }, log())(NOW);
    expect(r.as_of).toBe(hoursAgo(10));
    expect(r.is_stale).toBe(false);
    expect(r.stale_after_hours).toBe(13);
    expect(r.jobs.map((j) => j.job)).toEqual([...EVENT_SCHEDULE_JOBS]);
  });

  it('is stale when the oldest job is beyond 13h', async () => {
    const r = await createEventDataAsOfProvider({ latestSuccessAt: () => Promise.resolve(hoursAgo(14)) }, log())(NOW);
    expect(r.is_stale).toBe(true);
    expect(r.as_of).toBe(hoursAgo(14));
  });

  it('a job that never succeeded yields as_of null and stale (no fake freshness)', async () => {
    const r = await createEventDataAsOfProvider(
      { latestSuccessAt: (job) => Promise.resolve(job === 'ingest:jp-cpi-schedule' ? null : hoursAgo(1)) },
      log(),
    )(NOW);
    expect(r.as_of).toBeNull();
    expect(r.is_stale).toBe(true);
  });

  it('a failed log read does not throw: it counts as unknown and stale, and is logged', async () => {
    const l = log();
    const r = await createEventDataAsOfProvider(
      {
        latestSuccessAt: (job) =>
          job === 'ingest:us-more-schedules' ? Promise.reject(new Error('db down')) : Promise.resolve(hoursAgo(1)),
      },
      l,
    )(NOW);
    expect(r.as_of).toBeNull();
    expect(r.is_stale).toBe(true);
    expect(l.warn).toHaveBeenCalledTimes(1);
  });

  it('caches the reads within the TTL but recomputes staleness against the new now', async () => {
    const base = new Date(NOW.getTime());
    const latestSuccessAt = vi.fn(() => Promise.resolve(hoursAgo(13 - 20 / 3600, base)));
    const provider = createEventDataAsOfProvider({ latestSuccessAt }, log());
    const first = await provider(base);
    expect(first.is_stale).toBe(false);
    const calls = latestSuccessAt.mock.calls.length;
    const later = new Date(base.getTime() + 30_000);
    const second = await provider(later);
    expect(latestSuccessAt.mock.calls.length).toBe(calls);
    expect(second.is_stale).toBe(true); // 13h - 20s + 30s > 13h
    const afterTtl = new Date(base.getTime() + EVENT_DATA_AS_OF_TTL_MS);
    await provider(afterTtl);
    expect(latestSuccessAt.mock.calls.length).toBe(calls * 2);
  });
});
