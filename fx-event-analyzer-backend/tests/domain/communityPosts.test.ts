import { describe, expect, it } from 'vitest';
import {
  charLength,
  contentStateFor,
  decodeCursor,
  encodeCursor,
  generateDisplayName,
  isReservedDisplayName,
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
    for (const key of allKeys(item)) expect(key).not.toMatch(/parent|repl|like/i);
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
