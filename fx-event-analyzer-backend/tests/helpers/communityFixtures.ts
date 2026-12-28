import type { CommunityCommentRow, CommunityPostRow } from '../../src/domain/communityPosts.js';
import type { CommunityAuthorRow } from '../../src/repositories/communityPostsRepository.js';

/** Plain data builders for the community route tests (fictional ids; no mocks in here). */
export const COMMUNITY_USER_ID = '11111111-2222-3333-4444-555555555555';
export const COMMUNITY_AUTHOR_ID = 'aaaaaaaa-0000-4000-8000-000000000001';
export const OTHER_AUTHOR_ID = 'aaaaaaaa-0000-4000-8000-000000000002';
export const POST_ID = 'bbbbbbbb-0000-4000-8000-000000000001';
export const COMMENT_ID = 'cccccccc-0000-4000-8000-000000000001';
// seed.sql の USDJPY と同じ形(第 3 群が 0000 = RFC の版なし)。z.string().uuid() では拒否される形で、z.guid() で通ることを単体テストでも確かめる。
export const FX_PAIR_ID = '20000000-0000-0000-0000-000000000001';
export const EVENT_ID = 'eeeeeeee-0000-4000-8000-000000000001';

export function authorRow(overrides: Partial<CommunityAuthorRow> = {}): CommunityAuthorRow {
  return {
    id: COMMUNITY_AUTHOR_ID,
    user_id: COMMUNITY_USER_ID,
    handle: null,
    display_name: 'ユーザー0001',
    status: 'active',
    terms_version: 1,
    terms_accepted_at: '2026-12-02T00:00:00+00:00',
    created_at: '2026-12-02T00:00:00+00:00',
    ...overrides,
  };
}

export function postRow(overrides: Partial<CommunityPostRow> = {}): CommunityPostRow {
  return {
    id: POST_ID,
    author_id: OTHER_AUTHOR_ID,
    kind: 'ANALYSIS',
    title: 'タイトル',
    body: '本文',
    status: 'published',
    fx_pair_id: FX_PAIR_ID,
    event_id: EVENT_ID,
    like_count: 2,
    comment_count: 1,
    save_count: 0,
    created_at: '2026-12-02T01:02:03.123456+00:00',
    edited_at: null,
    author: { id: OTHER_AUTHOR_ID, handle: null, display_name: 'ユーザー0002' },
    fx_pair: { id: FX_PAIR_ID, symbol: 'USDJPY' },
    event: {
      id: EVENT_ID,
      release_datetime: '2026-12-05T13:30:00+00:00',
      indicator: { name: 'Non-Farm Payrolls', display_name: '米雇用統計' },
    },
    prediction: null,
    ...overrides,
  };
}

export function commentRow(overrides: Partial<CommunityCommentRow> = {}): CommunityCommentRow {
  return {
    id: COMMENT_ID,
    post_id: POST_ID,
    author_id: OTHER_AUTHOR_ID,
    body: 'コメント',
    status: 'published',
    created_at: '2026-12-02T02:00:00.000500+00:00',
    author: { id: OTHER_AUTHOR_ID, handle: null, display_name: 'ユーザー0002' },
    ...overrides,
  };
}

/** Every key anywhere in a JSON value (to prove there is no price / chart key in a response). */
export function allKeys(value: unknown, keys: Set<string> = new Set()): Set<string> {
  if (Array.isArray(value)) {
    for (const item of value) allKeys(item, keys);
  } else if (typeof value === 'object' && value !== null) {
    for (const [key, inner] of Object.entries(value)) {
      // 注目価格帯 (focus_price_band: {low, high}) is the one price-shaped field the owner designed in: a user-entered band, no market data.
      if (key === 'focus_price_band') continue;
      keys.add(key);
      allKeys(inner, keys);
    }
  }
  return keys;
}

export const FORBIDDEN_PRICE_KEY_PATTERN = /price|pips?|chart|ohlc|rate$|accuracy|result|hit_rate/i;

/**
 * B6: the fixed fictional cast shared by the community route tests (users A / B / C and their author rows).
 * "A" is the same user as COMMUNITY_USER_ID / COMMUNITY_AUTHOR_ID (the one the mocked JWT authenticates as);
 * "B" is OTHER_AUTHOR_ID (the author of postRow() / commentRow() by default). All ids and names are fictional.
 */
export const USER_B_ID = '99999999-2222-3333-4444-555555555555';
export const USER_C_ID = '88888888-2222-3333-4444-555555555555';
export const AUTHOR_C_ID = 'aaaaaaaa-0000-4000-8000-000000000003';
export const CAST = {
  A: { userId: COMMUNITY_USER_ID, authorId: COMMUNITY_AUTHOR_ID, displayName: 'ユーザーA' },
  B: { userId: USER_B_ID, authorId: OTHER_AUTHOR_ID, displayName: 'ユーザーB' },
  C: { userId: USER_C_ID, authorId: AUTHOR_C_ID, displayName: 'ユーザーC' },
} as const;

/** The non-public post statuses and the state a viewer is told about (frame or nothing). */
export const NON_PUBLIC_POST_STATES = [
  ['hidden', 'MODERATED'],
  ['removed', 'MODERATED'],
  ['restricted', 'UNDER_REVIEW'],
  ['deleted_by_author', 'DELETED_BY_AUTHOR'],
] as const;
