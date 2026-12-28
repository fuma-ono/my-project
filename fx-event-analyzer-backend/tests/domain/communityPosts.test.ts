import { describe, expect, it } from 'vitest';
import {
  bandValueToString,
  charLength,
  contentStateFor,
  decodeCommentCursor,
  decodeCursor,
  encodeCommentCursor,
  encodeCursor,
  focusBandProblem,
  generateDisplayName,
  isReservedDisplayName,
  normalizeDecimalString,
  pageOf,
  toCommunityCommentItem,
  toCommunityPostItem,
} from '../../src/domain/communityPosts.js';
import {
  allKeys,
  authorRow,
  commentRow,
  COMMUNITY_AUTHOR_ID,
  FORBIDDEN_PRICE_KEY_PATTERN,
  OTHER_AUTHOR_ID,
  postRow,
} from '../helpers/communityFixtures.js';

const noFlags = { likedPostIds: new Set<string>(), savedPostIds: new Set<string>() };

describe('contentStateFor', () => {
  it('maps every stored status; held is visible to its author only', () => {
    expect(contentStateFor('published', false)).toBe('PUBLISHED');
    expect(contentStateFor('held', true)).toBe('HELD');
    expect(contentStateFor('held', false)).toBeNull();
    expect(contentStateFor('restricted', false)).toBe('UNDER_REVIEW');
    expect(contentStateFor('hidden', false)).toBe('MODERATED');
    expect(contentStateFor('removed', true)).toBe('MODERATED');
    expect(contentStateFor('deleted_by_author', false)).toBe('DELETED_BY_AUTHOR');
  });
});

describe('charLength / display names', () => {
  it('counts code points like Postgres char_length', () => {
    expect(charLength('abc')).toBe(3);
    expect(charLength('😀😀')).toBe(2);
    expect('😀😀'.length).toBe(4);
  });

  it('rejects names that look like the operator', () => {
    expect(isReservedDisplayName('運営チーム')).toBe(true);
    expect(isReservedDisplayName('Official_Bot')).toBe(true);
    expect(isReservedDisplayName('ユーザー1234')).toBe(false);
  });

  it('generates a padded auto name', () => {
    expect(generateDisplayName(() => 0)).toBe('ユーザー0000');
    expect(generateDisplayName(() => 0.99999)).toBe('ユーザー9999');
  });
});

describe('cursor', () => {
  const cursor = { createdAt: '2026-12-02T01:02:03.123456+00:00', id: 'bbbbbbbb-0000-4000-8000-000000000001' };

  it('round-trips the exact timestamp string', () => {
    expect(decodeCursor(encodeCursor(cursor))).toEqual(cursor);
  });

  it('rejects malformed cursors', () => {
    expect(decodeCursor('not-base64-json')).toBeNull();
    expect(decodeCursor(Buffer.from('{"c":"x","i":"y"}').toString('base64url'))).toBeNull();
    expect(decodeCursor(Buffer.from('[]').toString('base64url'))).toBeNull();
    expect(
      decodeCursor(Buffer.from(JSON.stringify({ c: cursor.createdAt, i: 'no' })).toString('base64url')),
    ).toBeNull();
  });
});

describe('pageOf', () => {
  const rows = ['1', '2', '3'].map((n) => ({
    id: `bbbbbbbb-0000-4000-8000-00000000000${n}`,
    created_at: `2026-12-02T00:00:0${n}+00:00`,
  }));

  it('returns a next cursor from the last returned row only when there is another row', () => {
    const page = pageOf(rows, 2);
    expect(page.items).toHaveLength(2);
    expect(decodeCursor(page.nextCursor ?? '')).toEqual({ createdAt: rows[1]!.created_at, id: rows[1]!.id });
    expect(pageOf(rows, 3).nextCursor).toBeNull();
    expect(pageOf([], 10)).toEqual({ items: [], nextCursor: null });
  });
});

describe('toCommunityPostItem', () => {
  it('shapes a published post: no price keys, attachments empty, prediction UNVERIFIED', () => {
    const row = postRow({
      kind: 'PREDICTION',
      prediction: { direction: 'UP', window_minutes: 30 },
    });
    const item = toCommunityPostItem(row, COMMUNITY_AUTHOR_ID, {
      likedPostIds: new Set([row.id]),
      savedPostIds: new Set(),
    });
    expect(item).toMatchObject({
      id: row.id,
      state: 'PUBLISHED',
      is_mine: false,
      liked_by_me: true,
      saved_by_me: false,
      attachments: [],
      prediction: { direction: 'UP', window_minutes: 30, status: 'UNVERIFIED' },
      event: { name: '米雇用統計', release_date: '2026-12-05T13:30:00Z' },
      fx_pair: { symbol: 'USDJPY' },
      created_at: '2026-12-02T01:02:03Z',
    });
    for (const key of allKeys(item)) expect(key).not.toMatch(FORBIDDEN_PRICE_KEY_PATTERN);
  });

  it('returns a frame (no body, no author) for moderated / under review / deleted posts', () => {
    for (const [status, state] of [
      ['hidden', 'MODERATED'],
      ['removed', 'MODERATED'],
      ['restricted', 'UNDER_REVIEW'],
      ['deleted_by_author', 'DELETED_BY_AUTHOR'],
    ] as const) {
      const item = toCommunityPostItem(postRow({ status }), null, noFlags);
      expect(item).toEqual({ id: postRow().id, state, created_at: '2026-12-02T01:02:03Z' });
    }
  });

  it("hides someone else's held post and shows the author their own as HELD", () => {
    expect(toCommunityPostItem(postRow({ status: 'held' }), null, noFlags)).toBeNull();
    const own = authorRow();
    expect(toCommunityPostItem(postRow({ status: 'held', author_id: own.id }), own.id, noFlags)).toMatchObject({
      state: 'HELD',
      is_mine: true,
    });
  });
});

describe('toCommunityCommentItem', () => {
  it('shapes a published comment (no replies / likes keys) and frames the rest', () => {
    const item = toCommunityCommentItem(commentRow(), COMMUNITY_AUTHOR_ID);
    expect(item).toMatchObject({
      state: 'PUBLISHED',
      body: 'コメント',
      is_mine: false,
      created_at: '2026-12-02T02:00:00Z',
    });
    // Without extras there is no reply count and no like key; a top-level comment has parent_comment_id null.
    expect(item).toMatchObject({ parent_comment_id: null });
    for (const key of allKeys(item)) expect(key).not.toMatch(/repl|like/i);
    expect(toCommunityCommentItem(commentRow({ status: 'hidden' }), null)).toEqual({
      id: commentRow().id,
      state: 'MODERATED',
      created_at: '2026-12-02T02:00:00Z',
    });
    expect(toCommunityCommentItem(commentRow({ status: 'restricted' }), null)).toMatchObject({ state: 'UNDER_REVIEW' });
  });

  it('hides held comments from everyone but their author', () => {
    expect(toCommunityCommentItem(commentRow({ status: 'held' }), null)).toBeNull();
    expect(
      toCommunityCommentItem(commentRow({ status: 'held', author_id: COMMUNITY_AUTHOR_ID }), COMMUNITY_AUTHOR_ID),
    ).toMatchObject({
      state: 'HELD',
      is_mine: true,
    });
  });
});

describe('comment cursors (a cursor belongs to its sort)', () => {
  const base = { createdAt: '2026-12-02T01:02:03.123456+00:00', id: 'cccccccc-0000-4000-8000-000000000001' };

  it('round-trips per sort and keeps the oldest cursor identical to the original list cursor', () => {
    expect(encodeCommentCursor('oldest', base)).toBe(encodeCursor(base));
    expect(decodeCommentCursor(encodeCommentCursor('oldest', base), 'oldest')).toEqual(base);
    expect(decodeCommentCursor(encodeCommentCursor('latest', base), 'latest')).toEqual(base);
    expect(decodeCommentCursor(encodeCommentCursor('popular', { ...base, likes: 7 }), 'popular')).toEqual({
      ...base,
      likes: 7,
    });
  });

  it('rejects a cursor used with another sort, and malformed popular cursors', () => {
    const oldest = encodeCommentCursor('oldest', base);
    const latest = encodeCommentCursor('latest', base);
    const popular = encodeCommentCursor('popular', { ...base, likes: 1 });
    for (const [cursor, order] of [
      [oldest, 'latest'],
      [oldest, 'popular'],
      [latest, 'oldest'],
      [latest, 'popular'],
      [popular, 'oldest'],
      [popular, 'latest'],
    ] as const) {
      expect(decodeCommentCursor(cursor, order)).toBeNull();
    }
    expect(decodeCommentCursor('not-a-cursor', 'latest')).toBeNull();
    const negative = Buffer.from(JSON.stringify({ c: base.createdAt, i: base.id, s: 'popular', l: -1 })).toString(
      'base64url',
    );
    expect(decodeCommentCursor(negative, 'popular')).toBeNull();
    const noLikes = Buffer.from(JSON.stringify({ c: base.createdAt, i: base.id, s: 'popular' })).toString('base64url');
    expect(decodeCommentCursor(noLikes, 'popular')).toBeNull();
  });
});

describe('toCommunityCommentItem extras (replies, likes)', () => {
  it('adds parent_comment_id, reply_count and the like fields only when given', () => {
    expect(
      toCommunityCommentItem(commentRow(), null, {
        parentCommentId: null,
        replyCount: 2,
        like: { like_count: 3, liked_by_me: true },
      }),
    ).toMatchObject({ parent_comment_id: null, reply_count: 2, like_count: 3, liked_by_me: true });
    const reply = toCommunityCommentItem(commentRow(), null, { parentCommentId: 'p1' });
    expect(reply).toMatchObject({ parent_comment_id: 'p1' });
    expect(Object.keys(reply!)).not.toContain('reply_count');
    expect(Object.keys(reply!)).not.toContain('like_count');
  });

  it('frames stay minimal: parent only for a reply, reply_count only above 0, never a like field', () => {
    const frame = (extras: object) => toCommunityCommentItem(commentRow({ status: 'hidden' }), null, extras);
    expect(frame({ replyCount: 0, like: { like_count: 1, liked_by_me: false } })).toEqual({
      id: commentRow().id,
      state: 'MODERATED',
      created_at: '2026-12-02T02:00:00Z',
    });
    expect(frame({ replyCount: 2 })).toMatchObject({ reply_count: 2 });
    expect(frame({ parentCommentId: 'p1' })).toMatchObject({ parent_comment_id: 'p1' });
  });

  it('the author carries the bio (null when unset)', () => {
    const withBio = toCommunityCommentItem(
      commentRow({ author: { id: OTHER_AUTHOR_ID, handle: null, display_name: 'x', bio: '自己紹介' } }),
      null,
    );
    expect(withBio).toMatchObject({ author: { bio: '自己紹介' } });
    expect(toCommunityCommentItem(commentRow(), null)).toMatchObject({ author: { bio: null } });
  });
});

describe('focus price band helpers', () => {
  it.each([
    ['150.500', '150.5'],
    ['150.0', '150'],
    ['150', '150'],
    ['0150.10', '150.1'],
    ['0.5000', '0.5'],
    ['0.0001', '0.0001'],
  ])('normalizeDecimalString(%s) = %s', (input, expected) => {
    expect(normalizeDecimalString(input)).toBe(expected);
  });

  it.each([
    [0.5, '0.5'],
    ['150.25000', '150.25'],
    [150, '150'],
    [1.0855, '1.0855'],
  ])('bandValueToString(%s) = %s', (input, expected) => {
    expect(bandValueToString(input)).toBe(expected);
  });

  it('focusBandProblem: order, shape and the per-pair range', () => {
    expect(focusBandProblem({ low: '150', high: '151' }, 'USDJPY')).toBeNull();
    expect(focusBandProblem({ low: '1.0850', high: '1.0900' }, 'EURUSD')).toBeNull();
    expect(focusBandProblem({ low: '2300.5', high: '2350' }, 'XAUUSD')).toBeNull();
    expect(focusBandProblem({ low: '151', high: '150' }, 'USDJPY')).toBe('FOCUS_BAND_INVALID');
    expect(focusBandProblem({ low: '150', high: '150' }, 'USDJPY')).toBe('FOCUS_BAND_INVALID');
    expect(focusBandProblem({ low: '150.123456', high: '151' }, 'USDJPY')).toBe('FOCUS_BAND_INVALID');
    expect(focusBandProblem({ low: '1', high: '1e3' }, 'USDJPY')).toBe('FOCUS_BAND_INVALID');
    expect(focusBandProblem({ low: '0.5', high: '1.5' }, 'USDJPY')).toBe('FOCUS_BAND_OUT_OF_RANGE');
    expect(focusBandProblem({ low: '999', high: '1000.00001' }, 'USDJPY')).toBe('FOCUS_BAND_OUT_OF_RANGE');
    expect(focusBandProblem({ low: '0', high: '0.0001' }, 'EURUSD')).toBe('FOCUS_BAND_OUT_OF_RANGE');
    expect(focusBandProblem({ low: '90000', high: '100001' }, 'EURUSD')).toBe('FOCUS_BAND_OUT_OF_RANGE');
  });
});
