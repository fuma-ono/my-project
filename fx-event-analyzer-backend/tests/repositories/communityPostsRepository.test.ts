import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it, vi } from 'vitest';
import { ApiError } from '../../src/errors/ApiError.js';
import {
  editFocusBand,
  getAuthorBios,
  getCommentLikeStats,
  getReplyCounts,
  getViewerPostFlags,
  insertPost,
  insertReply,
  listComments,
  normalizePostRow,
  setCommentLike,
  throwMappedCommunityError,
} from '../../src/repositories/communityPostsRepository.js';
import { postRow } from '../helpers/communityFixtures.js';

function mapped(error: { code?: string; hint?: string | null }): unknown {
  try {
    throwMappedCommunityError(error);
  } catch (thrown) {
    return thrown;
  }
  return undefined;
}

describe('throwMappedCommunityError', () => {
  it('maps P0429 to 429 RATE_LIMITED with the SQL hint as the reason', () => {
    const error = mapped({ code: 'P0429', hint: 'COOLDOWN' }) as ApiError;
    expect(error).toBeInstanceOf(ApiError);
    expect(error.statusCode).toBe(429);
    expect(error.details).toEqual({ reason: 'COOLDOWN' });
  });

  it('maps P0404 to 404 and P0403 to 403 with the hint', () => {
    expect((mapped({ code: 'P0404' }) as ApiError).statusCode).toBe(404);
    const forbidden = mapped({ code: 'P0403', hint: 'EDIT_WINDOW_EXPIRED' }) as ApiError;
    expect(forbidden.statusCode).toBe(403);
    expect(forbidden.details).toEqual({ reason: 'EDIT_WINDOW_EXPIRED' });
  });

  it('rethrows anything else unchanged (becomes a 500)', () => {
    const original = { code: '42501', message: 'denied' };
    expect(mapped(original)).toBe(original);
  });
});

describe('normalizePostRow', () => {
  it('accepts the prediction embed as an object, an array, or null', () => {
    const prediction = { direction: 'UP', window_minutes: 15 };
    expect(normalizePostRow({ ...postRow(), prediction }).prediction).toEqual(prediction);
    expect(normalizePostRow({ ...postRow(), prediction: [prediction] }).prediction).toEqual(prediction);
    expect(normalizePostRow({ ...postRow(), prediction: [] }).prediction).toBeNull();
    expect(normalizePostRow({ ...postRow(), prediction: null }).prediction).toBeNull();
  });
});

/** A fake client: rpc() answers from a table by function name; from(table) is a chainable, awaitable query returning `rows[table]`. */
function fakeClient(options: {
  rpc?: Record<string, { data?: unknown; error?: unknown }>;
  rows?: Record<string, { data?: unknown; error?: unknown }>;
}) {
  const rpcCalls: { fn: string; args: unknown }[] = [];
  const rpc = vi.fn((fn: string, args: unknown) => {
    rpcCalls.push({ fn, args });
    const result = { data: null, error: null, ...(options.rpc?.[fn] ?? {}) };
    return Object.assign(Promise.resolve(result), { single: () => Promise.resolve(result) });
  });
  const from = vi.fn((table: string) => {
    const result = { data: [], error: null, ...(options.rows?.[table] ?? {}) };
    const chain: Record<string, unknown> = {};
    for (const method of ['select', 'in', 'eq', 'order', 'limit']) chain[method] = () => chain;
    chain.then = (resolve: (value: unknown) => unknown) => Promise.resolve(result).then(resolve);
    return chain;
  });
  return { client: { rpc, from } as unknown as SupabaseClient, rpcCalls, from };
}

describe('throwMappedCommunityError: reply parents', () => {
  it('maps 22023 with a hint to 422 with that reason; without a hint it stays unchanged', () => {
    const error = mapped({ code: '22023', hint: 'PARENT_IS_REPLY' }) as ApiError;
    expect(error.statusCode).toBe(422);
    expect(error.details).toEqual({ reason: 'PARENT_IS_REPLY' });
    const plain = { code: '22023', hint: null };
    expect(mapped(plain)).toBe(plain);
  });
});

describe('comment repository functions', () => {
  const ID1 = 'cccccccc-0000-4000-8000-000000000001';
  const ID2 = 'cccccccc-0000-4000-8000-000000000002';

  it('listComments keeps the order of comment_list_page and attaches the sort like_count', async () => {
    const { client, rpcCalls } = fakeClient({
      rpc: {
        comment_list_page: {
          data: [
            { id: ID2, like_count: 5 },
            { id: ID1, like_count: 1 },
          ],
        },
      },
      rows: { comments: { data: [{ id: ID1 }, { id: ID2 }] } },
    });
    const rows = await listComments(client, {
      postId: 'p',
      viewerAuthorId: 'a',
      excludeAuthorIds: ['x'],
      order: 'popular',
      cursor: { createdAt: '2026-12-02T01:00:00.000001+00:00', id: ID1, likes: 3 },
      limit: 2,
    });
    expect(rows.map((r) => [r.id, r.sort_like_count])).toEqual([
      [ID2, 5],
      [ID1, 1],
    ]);
    expect(rpcCalls[0]).toEqual({
      fn: 'comment_list_page',
      args: {
        p_post_id: 'p',
        p_viewer_author_id: 'a',
        p_exclude_author_ids: ['x'],
        p_parent_id: null,
        p_sort: 'popular',
        p_cursor_likes: 3,
        p_cursor_created_at: '2026-12-02T01:00:00.000001+00:00',
        p_cursor_id: ID1,
        p_limit: 3,
      },
    });
  });

  it('listComments defaults to oldest / top-level and passes a reply parent; an empty page reads no rows', async () => {
    const { client, rpcCalls, from } = fakeClient({ rpc: { comment_list_page: { data: [] } } });
    expect(
      await listComments(client, { postId: 'p', viewerAuthorId: null, excludeAuthorIds: [], limit: 10, parentId: ID1 }),
    ).toEqual([]);
    expect(rpcCalls[0]!.args).toMatchObject({ p_sort: 'oldest', p_parent_id: ID1, p_cursor_id: null, p_limit: 11 });
    expect(from).not.toHaveBeenCalled();
  });

  it('like stats, reply counts and likes are thin wrappers over the SQL functions', async () => {
    const { client, rpcCalls } = fakeClient({
      rpc: {
        comment_like_stats: { data: [{ comment_id: ID1, like_count: 2, liked_by_me: true }] },
        comment_reply_counts: { data: [{ parent_comment_id: ID1, reply_count: 4 }] },
        comment_like_add: { data: true },
        comment_like_remove: { data: false },
      },
    });
    expect((await getCommentLikeStats(client, [ID1, ID1], 'u')).get(ID1)).toEqual({ like_count: 2, liked_by_me: true });
    expect((await getReplyCounts(client, [ID1], 'a', ['x'])).get(ID1)).toBe(4);
    expect(await setCommentLike(client, ID1, 'u', true)).toBe(true);
    expect(await setCommentLike(client, ID1, 'u', false)).toBe(false);
    expect(rpcCalls.map((c) => c.fn)).toEqual([
      'comment_like_stats',
      'comment_reply_counts',
      'comment_like_add',
      'comment_like_remove',
    ]);
    expect(rpcCalls[0]!.args).toEqual({ p_comment_ids: [ID1], p_viewer_id: 'u' });
    expect((await getCommentLikeStats(client, [], 'u')).size).toBe(0);
    expect(rpcCalls).toHaveLength(4);
  });

  it('insertReply returns the new id and maps the SQL errors', async () => {
    const ok = fakeClient({ rpc: { comment_insert_reply: { data: ID2 } } });
    expect(await insertReply(ok.client, 'p', 'a', ID1, 'body')).toBe(ID2);
    expect(ok.rpcCalls[0]!.args).toMatchObject({ p_parent_comment_id: ID1, p_status: 'published', p_max_per_day: 30 });
    const bad = fakeClient({
      rpc: { comment_insert_reply: { error: { code: '22023', hint: 'INVALID_PARENT_COMMENT' } } },
    });
    await expect(insertReply(bad.client, 'p', 'a', ID1, 'body')).rejects.toMatchObject({ statusCode: 422 });
    const missing = fakeClient({ rpc: { comment_insert_reply: { error: { code: 'P0404' } } } });
    await expect(insertReply(missing.client, 'p', 'a', ID1, 'body')).rejects.toMatchObject({ statusCode: 404 });
  });
});

describe('focus band repository functions', () => {
  it('insertPost uses community_insert_post without a band and post_insert_with_focus_band with one', async () => {
    const plain = fakeClient({ rpc: { community_insert_post: { data: { id: 'new' } } } });
    expect(
      await insertPost(plain.client, { authorId: 'a', title: 't', body: 'b', fxPairId: null, eventId: null }),
    ).toBe('new');
    expect(plain.rpcCalls[0]!.fn).toBe('community_insert_post');
    const banded = fakeClient({ rpc: { post_insert_with_focus_band: { data: 'new2' } } });
    expect(
      await insertPost(banded.client, {
        authorId: 'a',
        title: 't',
        body: 'b',
        fxPairId: 'f',
        eventId: null,
        focusPriceBand: { low: '150', high: '151.5' },
      }),
    ).toBe('new2');
    expect(banded.rpcCalls[0]).toMatchObject({
      fn: 'post_insert_with_focus_band',
      args: { p_band_low: '150', p_band_high: '151.5', p_title: 't', p_max_posts_per_day: 5 },
    });
  });

  it('editFocusBand sets or clears and maps the edit-window error', async () => {
    const { client, rpcCalls } = fakeClient({});
    await editFocusBand(client, 'p', 'a', { low: '1.1', high: '1.2' });
    await editFocusBand(client, 'p', 'a', null);
    expect(rpcCalls[0]!.args).toMatchObject({
      p_band_low: '1.1',
      p_band_high: '1.2',
      p_clear: false,
      p_edit_window_minutes: 15,
    });
    expect(rpcCalls[1]!.args).toMatchObject({ p_band_low: null, p_band_high: null, p_clear: true });
    const expired = fakeClient({
      rpc: { post_edit_focus_band: { error: { code: 'P0403', hint: 'EDIT_WINDOW_EXPIRED' } } },
    });
    await expect(editFocusBand(expired.client, 'p', 'a', null)).rejects.toMatchObject({ statusCode: 403 });
  });

  it('getViewerPostFlags returns the bands as normalized strings, and tolerates a missing table', async () => {
    const rows = fakeClient({
      rows: {
        post_focus_bands: {
          data: [
            { post_id: 'p1', low: 150.5, high: '151.00000' },
            { post_id: 'p2', low: 1.0855, high: 1.09 },
          ],
        },
      },
    });
    const flags = await getViewerPostFlags(rows.client, 'u', ['p1', 'p2']);
    expect(flags.focusBands?.get('p1')).toEqual({ low: '150.5', high: '151' });
    expect(flags.focusBands?.get('p2')).toEqual({ low: '1.0855', high: '1.09' });
    const missing = fakeClient({ rows: { post_focus_bands: { data: null, error: { code: 'PGRST205' } } } });
    expect((await getViewerPostFlags(missing.client, 'u', ['p1'])).focusBands?.size).toBe(0);
    const broken = fakeClient({ rows: { post_focus_bands: { data: null, error: { code: '42501' } } } });
    await expect(getViewerPostFlags(broken.client, 'u', ['p1'])).rejects.toMatchObject({ code: '42501' });
  });

  it('getAuthorBios maps id to bio and skips authors without one', async () => {
    const { client } = fakeClient({
      rows: {
        community_authors: {
          data: [
            { id: 'a1', bio: '自己紹介' },
            { id: 'a2', bio: null },
            { id: 'a3', bio: '' },
          ],
        },
      },
    });
    expect([...(await getAuthorBios(client, ['a1', 'a2', 'a3', 'a1']))]).toEqual([['a1', '自己紹介']]);
    expect((await getAuthorBios(client, [])).size).toBe(0);
  });
});
