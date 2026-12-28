import { describe, expect, it } from 'vitest';
import {
  COMMUNITY_TOMBSTONE_AUTHOR_ID,
  decodeRecommendedCursor,
  encodeRecommendedCursor,
  pageRecommended,
  rankRecommended,
  RECOMMENDED_MAX_ITEMS,
  recommendedScore,
} from '../../src/domain/communityFollows.js';
import { postRow } from '../helpers/communityFixtures.js';

const NOW = new Date('2026-12-28T12:00:00.000Z');
const hoursAgo = (hours: number) => new Date(NOW.getTime() - hours * 3_600_000).toISOString();
const id = (n: number) => `bbbbbbbb-0000-4000-8000-${String(n).padStart(12, '0')}`;

describe('recommendedScore', () => {
  it('weights likes 1, comments 2, saves 3', () => {
    const score = recommendedScore(
      { like_count: 2, comment_count: 1, save_count: 1, created_at: NOW.toISOString() },
      NOW,
    );
    expect(score).toBe(2 + 2 + 3);
  });

  it('halves every 24 hours', () => {
    const base = { like_count: 8, comment_count: 0, save_count: 0 };
    expect(recommendedScore({ ...base, created_at: hoursAgo(24) }, NOW)).toBeCloseTo(4);
    expect(recommendedScore({ ...base, created_at: hoursAgo(48) }, NOW)).toBeCloseTo(2);
  });

  it('a post dated in the future is not boosted above its raw engagement', () => {
    expect(recommendedScore({ like_count: 4, comment_count: 0, save_count: 0, created_at: hoursAgo(-5) }, NOW)).toBe(4);
  });
});

describe('rankRecommended', () => {
  it('orders by score, then newest, then id; the result is deterministic', () => {
    const rows = [
      postRow({ id: id(1), like_count: 0, created_at: hoursAgo(1) }),
      postRow({ id: id(2), like_count: 10, created_at: hoursAgo(48) }), // 10 * 0.25 = 2.5
      postRow({ id: id(3), like_count: 3, created_at: hoursAgo(1) }), // ~2.9
      postRow({ id: id(4), like_count: 0, created_at: hoursAgo(2) }),
      postRow({ id: id(5), like_count: 0, created_at: hoursAgo(2) }),
    ];
    const order = rankRecommended(rows, NOW).map((row) => row.id);
    expect(order).toEqual([id(3), id(2), id(1), id(5), id(4)]);
    expect(rankRecommended([...rows].reverse(), NOW).map((row) => row.id)).toEqual(order);
  });

  it('drops non-published posts, the tombstone author and posts older than 7 days', () => {
    const rows = [
      postRow({ id: id(1), like_count: 50, status: 'held' }),
      postRow({ id: id(2), like_count: 50, status: 'restricted' }),
      postRow({ id: id(3), like_count: 50, status: 'hidden' }),
      postRow({ id: id(4), like_count: 50, status: 'removed' }),
      postRow({ id: id(5), like_count: 50, status: 'deleted_by_author' }),
      postRow({ id: id(6), like_count: 50, author_id: COMMUNITY_TOMBSTONE_AUTHOR_ID }),
      postRow({ id: id(7), like_count: 50, created_at: hoursAgo(24 * 7 + 1) }),
      postRow({ id: id(8), like_count: 1, created_at: hoursAgo(1) }),
    ];
    expect(rankRecommended(rows, NOW).map((row) => row.id)).toEqual([id(8)]);
  });

  it('does not mutate its input', () => {
    const rows = [postRow({ id: id(1), like_count: 1 }), postRow({ id: id(2), like_count: 5 })];
    const copy = [...rows];
    rankRecommended(rows, NOW);
    expect(rows).toEqual(copy);
  });
});

describe('recommended cursor and paging', () => {
  it('round-trips and rejects malformed values', () => {
    const cursor = { offset: 20, asOf: NOW.toISOString() };
    expect(decodeRecommendedCursor(encodeRecommendedCursor(cursor))).toEqual(cursor);
    expect(decodeRecommendedCursor('not-a-cursor')).toBeNull();
    expect(decodeRecommendedCursor(encodeRecommendedCursor({ offset: -1, asOf: NOW.toISOString() }))).toBeNull();
    expect(decodeRecommendedCursor(encodeRecommendedCursor({ offset: 5, asOf: 'nope' }))).toBeNull();
    expect(
      decodeRecommendedCursor(encodeRecommendedCursor({ offset: RECOMMENDED_MAX_ITEMS + 1, asOf: NOW.toISOString() })),
    ).toBeNull();
  });

  it('pages the ranked list and stops at the end', () => {
    const ranked = Array.from({ length: 5 }, (_, i) => postRow({ id: id(i + 1) }));
    const first = pageRecommended(ranked, 0, 2, NOW.toISOString());
    expect(first.items.map((row) => row.id)).toEqual([id(1), id(2)]);
    expect(decodeRecommendedCursor(first.nextCursor!)).toEqual({ offset: 2, asOf: NOW.toISOString() });
    const last = pageRecommended(ranked, 4, 2, NOW.toISOString());
    expect(last.items.map((row) => row.id)).toEqual([id(5)]);
    expect(last.nextCursor).toBeNull();
  });

  it('never returns more than RECOMMENDED_MAX_ITEMS over all pages', () => {
    const ranked = Array.from({ length: 150 }, (_, i) => postRow({ id: id(i + 1) }));
    const page = pageRecommended(ranked, RECOMMENDED_MAX_ITEMS - 10, 20, NOW.toISOString());
    expect(page.items).toHaveLength(10);
    expect(page.nextCursor).toBeNull();
  });
});
