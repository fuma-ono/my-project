import { describe, expect, it } from 'vitest';
import {
  ACCURACY_MIN_GRADED,
  assignRanks,
  buildAccuracyRanking,
  buildPopularityRanking,
  buildStreakRanking,
  computeStreak,
  lookbackStart,
  summarizeAccuracy,
  topStrengths,
  weekStartJst,
} from '../../src/domain/communityRankings.js';

const author = (id: string, name = id) => ({ id, handle: null, display_name: name });

describe('weekStartJst', () => {
  it('returns the Japan-time Monday', () => {
    // 2026-12-28 is a Monday (JST). 2026-12-27T20:00Z = Monday 05:00 JST.
    expect(weekStartJst(new Date('2026-12-27T20:00:00Z'))).toBe('2026-12-28');
    // Sunday 14:59Z = Sunday 23:59 JST -> the week that started 2026-12-21.
    expect(weekStartJst(new Date('2026-12-27T14:59:00Z'))).toBe('2026-12-21');
    expect(weekStartJst(new Date('2026-12-30T03:00:00Z'))).toBe('2026-12-28');
  });
  it('lookbackStart is N weeks before that Monday (JST midnight, as a UTC instant)', () => {
    expect(lookbackStart(new Date('2026-12-30T03:00:00Z'), 2).toISOString()).toBe('2026-12-13T15:00:00.000Z');
  });
});

describe('computeStreak', () => {
  const now = '2026-12-28';
  it('counts consecutive weeks ending this week', () => {
    expect(computeStreak(['2026-12-28', '2026-12-21', '2026-12-14'], now)).toEqual({
      current_streak: 3,
      longest_streak: 3,
      active_weeks: 3,
    });
  });
  it('keeps a streak alive when only this week has no post yet', () => {
    expect(computeStreak(['2026-12-21', '2026-12-14'], now).current_streak).toBe(2);
  });
  it('breaks the streak after a missed week but remembers the longest', () => {
    const r = computeStreak(['2026-12-07', '2026-11-30', '2026-11-23', '2026-11-16'], now);
    expect(r).toEqual({ current_streak: 0, longest_streak: 4, active_weeks: 4 });
  });
  it('ignores duplicates and order; empty is zero', () => {
    expect(computeStreak(['2026-12-21', '2026-12-28', '2026-12-28'], now).current_streak).toBe(2);
    expect(computeStreak([], now)).toEqual({ current_streak: 0, longest_streak: 0, active_weeks: 0 });
  });
});

describe('rankings', () => {
  it('assignRanks shares ranks on ties', () => {
    expect(assignRanks([{ k: 'a' }, { k: 'a' }, { k: 'b' }], (x) => x.k).map((x) => x.rank)).toEqual([1, 1, 3]);
  });

  it('popularity = likes + followers; missing followers count as 0', () => {
    const ranking = buildPopularityRanking(
      [
        { ...author('a'), post_count: 3, like_total: 10 },
        { ...author('b'), post_count: 1, like_total: 2 },
        { ...author('c'), post_count: 2, like_total: 5 },
      ],
      new Map([['b', 20]]),
      2,
    );
    expect(ranking.map((r) => [r.id, r.score, r.rank])).toEqual([
      ['b', 22, 1],
      ['a', 10, 2],
    ]);
    expect(ranking[0]).toMatchObject({ like_total: 2, follower_count: 20 });
  });

  it('popularity works with no follower data at all (empty-safe)', () => {
    const ranking = buildPopularityRanking([{ ...author('a'), post_count: 1, like_total: 4 }], new Map(), 10);
    expect(ranking[0]).toMatchObject({ score: 4, follower_count: 0 });
  });

  it('streak ranking sorts by current streak, drops broken streaks', () => {
    const rows = [
      { ...author('a'), week_start: '2026-12-28' },
      { ...author('a'), week_start: '2026-12-21' },
      { ...author('b'), week_start: '2026-12-28' },
      { ...author('c'), week_start: '2026-11-02' },
    ];
    const ranking = buildStreakRanking(rows, '2026-12-28', 10);
    expect(ranking.map((r) => [r.id, r.current_streak, r.rank])).toEqual([
      ['a', 2, 1],
      ['b', 1, 2],
    ]);
  });

  it('summarizeAccuracy hides the hit rate under the minimum and ignores draws', () => {
    expect(summarizeAccuracy({ hits: 3, misses: 1, draws: 5 })).toMatchObject({ graded: 4, hit_rate: null });
    expect(summarizeAccuracy({ hits: 4, misses: 1, draws: 9 })).toMatchObject({ graded: 5, hit_rate: 80 });
    expect(ACCURACY_MIN_GRADED).toBe(5);
  });

  it('accuracy ranking only lists authors with enough graded predictions, best rate first', () => {
    const ranking = buildAccuracyRanking(
      [
        { ...author('a'), hits: 3, misses: 3, draws: 0 },
        { ...author('b'), hits: 5, misses: 1, draws: 0 },
        { ...author('c'), hits: 2, misses: 0, draws: 0 },
      ],
      10,
    );
    expect(ranking.map((r) => [r.id, r.hit_rate, r.rank])).toEqual([
      ['b', 83.3, 1],
      ['a', 50, 2],
    ]);
  });
});

describe('topStrengths', () => {
  it('counts per label, most frequent first, ignores unset values, caps at top N', () => {
    const items = topStrengths([
      { key: 'p1', label: 'USDJPY' },
      { key: 'p2', label: 'EURUSD' },
      { key: 'p1', label: 'USDJPY' },
      { key: null, label: null },
      { key: 'p3', label: 'GBPUSD' },
      { key: 'p4', label: 'AUDUSD' },
    ]);
    expect(items).toHaveLength(3);
    expect(items[0]).toEqual({ key: 'p1', label: 'USDJPY', post_count: 2 });
    expect(items.map((i) => i.label)).toEqual(['USDJPY', 'AUDUSD', 'EURUSD']);
  });
});
