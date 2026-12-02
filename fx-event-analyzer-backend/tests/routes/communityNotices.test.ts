import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { loadEnv } from '../../src/config/env.js';
import { isValidNoticeKey, NOTICE_BASE_KEYS } from '../../src/domain/communityNotices.js';
import { createModerationNotice } from '../../src/repositories/communityNoticesRepository.js';

/**
 * GET /community/me/notices, PUT /community/me/notices/:id/read (B8)。
 * JWT の検証はモック(外部通信なし)。DB は moderation_notices だけの小さな fake(eq / is / order / range / update / insert)。
 * 本物の DB での他人の分の見えなさは tests/integration/community-notices.test.ts(CI)。
 */
const TOKEN = 'eyJ.community-notices.sig';
const ME = '11111111-2222-3333-4444-555555555555';
const OTHER = '99999999-2222-3333-4444-555555555555';

vi.mock('../../src/auth/jwt.js', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../../src/auth/jwt.js')>();
  return {
    ...actual,
    verifySupabaseJwt: vi.fn((token: string | undefined) =>
      Promise.resolve(
        token === TOKEN
          ? { ok: true, payload: { sub: ME, email: 'a@example.com', exp: 9_999_999_999 } }
          : { ok: false, reason: token ? 'invalid' : 'missing' },
      ),
    ),
  };
});

type Row = Record<string, unknown>;

function noticeRow(n: number, userId: string, readAt: string | null = null): Row {
  const id = `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
  return {
    id,
    user_id: userId,
    notice_key: 'post_removed.spam',
    target_type: 'post',
    target_id: '33333333-3333-4333-8333-333333333333',
    created_at: new Date(Date.UTC(2026, 11, 1, 0, n)).toISOString(),
    read_at: readAt,
  };
}

/** moderation_notices だけを扱う fake。select / update / insert の列は、ここで使う形だけ。 */
function fakeNoticesClient(rows: Row[]): { client: SupabaseClient; rows: Row[]; tables: string[] } {
  const tables: string[] = [];
  const from = (table: string) => {
    tables.push(table);
    let working = rows;
    let patch: Row | null = null;
    let inserted: Row | null = null;
    let bounds: { from: number; to: number } | null = null;
    let single = false;
    const orderKeys: { column: string; direction: number }[] = [];

    const resolve = () => {
      if (inserted) return { data: inserted, error: null };
      if (patch) {
        for (const row of working) Object.assign(row, patch);
        return { data: null, error: null };
      }
      if (single) return { data: working[0] ?? null, error: null };
      const data = bounds ? working.slice(bounds.from, bounds.to + 1) : working;
      return { data, error: null, count: working.length };
    };

    const chain: Record<string, unknown> = {
      select: () => chain,
      insert: (row: Row) => {
        const created = {
          id: '77777777-7777-4777-8777-777777777777',
          created_at: new Date().toISOString(),
          read_at: null,
          ...row,
        };
        rows.push(created);
        inserted = created;
        return chain;
      },
      update: (value: Row) => {
        patch = value;
        return chain;
      },
      eq: (column: string, value: unknown) => {
        working = working.filter((row) => row[column] === value);
        return chain;
      },
      is: (column: string, value: unknown) => {
        working = working.filter((row) => row[column] === value);
        return chain;
      },
      order: (column: string, options: { ascending?: boolean } = {}) => {
        orderKeys.push({ column, direction: options.ascending === false ? -1 : 1 });
        working = [...working].sort((a, b) => {
          for (const key of orderKeys) {
            const left = String(a[key.column]);
            const right = String(b[key.column]);
            if (left !== right) return left < right ? -key.direction : key.direction;
          }
          return 0;
        });
        return chain;
      },
      range: (rangeFrom: number, to: number) => {
        bounds = { from: rangeFrom, to };
        return chain;
      },
      single: () => Promise.resolve(resolve()),
      maybeSingle: () => {
        single = true;
        return Promise.resolve(resolve());
      },
      then: (onFulfilled: (result: unknown) => unknown) => Promise.resolve(onFulfilled(resolve())),
    };
    return chain;
  };
  return { client: { from } as unknown as SupabaseClient, rows, tables };
}

const apps: FastifyInstance[] = [];
afterEach(async () => {
  await Promise.all(apps.splice(0).map((app) => app.close()));
});

async function appWith(rows: Row[]) {
  const { buildApp } = await import('../../src/app.js');
  const fake = fakeNoticesClient(rows);
  const app = buildApp({
    env: loadEnv({ SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_SERVICE_ROLE_KEY: 'service-role-key' }),
    supabase: fake.client,
    logger: false,
  });
  apps.push(app);
  await app.ready();
  const call = (method: 'GET' | 'PUT', url: string, authorized = true) =>
    app.inject({
      method,
      url: `/api/v1${url}`,
      ...(authorized ? { headers: { authorization: `Bearer ${TOKEN}` } } : {}),
    });
  return { call, fake };
}

interface ListBody {
  items: { id: string; notice_key: string; read_at: string | null; created_at: string; target_type: string | null }[];
  unread_count: number;
  has_more: boolean;
  next_offset: number | null;
}

describe('GET /api/v1/community/me/notices', () => {
  it('requires authentication', async () => {
    const { call } = await appWith([]);
    expect((await call('GET', '/community/me/notices', false)).statusCode).toBe(401);
  });

  it('returns only the caller own notices, newest first, with the template key and no free text', async () => {
    const { call } = await appWith([
      noticeRow(1, ME),
      noticeRow(2, OTHER),
      noticeRow(3, ME, '2026-12-01T01:00:00.000Z'),
    ]);
    const response = await call('GET', '/community/me/notices');
    expect(response.statusCode).toBe(200);
    const body = JSON.parse(response.body) as ListBody;
    expect(body.items.map((item) => item.id.slice(-2))).toEqual(['03', '01']);
    expect(body.items[0]).toEqual({
      id: '00000000-0000-4000-8000-000000000003',
      notice_key: 'post_removed.spam',
      target_type: 'post',
      target_id: '33333333-3333-4333-8333-333333333333',
      created_at: '2026-12-01T00:03:00Z',
      read_at: '2026-12-01T01:00:00Z',
    });
    expect(body.items[1]?.read_at).toBeNull();
    expect(body.unread_count).toBe(1);
    expect(JSON.stringify(body)).not.toContain(OTHER);
  });

  it('pages with limit / offset and reports has_more / next_offset', async () => {
    const rows = [1, 2, 3, 4, 5].map((n) => noticeRow(n, ME));
    const { call } = await appWith(rows);
    const first = JSON.parse((await call('GET', '/community/me/notices?limit=2')).body) as ListBody;
    expect(first.items.map((item) => item.id.slice(-2))).toEqual(['05', '04']);
    expect(first.has_more).toBe(true);
    expect(first.next_offset).toBe(2);
    const last = JSON.parse((await call('GET', '/community/me/notices?limit=2&offset=4')).body) as ListBody;
    expect(last.items.map((item) => item.id.slice(-2))).toEqual(['01']);
    expect(last.has_more).toBe(false);
    expect(last.next_offset).toBeNull();
  });

  it('filters unread_only', async () => {
    const { call } = await appWith([noticeRow(1, ME), noticeRow(2, ME, '2026-12-01T01:00:00.000Z')]);
    const body = JSON.parse((await call('GET', '/community/me/notices?unread_only=true')).body) as ListBody;
    expect(body.items.map((item) => item.id.slice(-2))).toEqual(['01']);
  });

  it('rejects out-of-range paging with 422', async () => {
    const { call } = await appWith([]);
    for (const query of ['limit=0', 'limit=51', 'offset=-1', 'unread_only=maybe']) {
      expect((await call('GET', `/community/me/notices?${query}`)).statusCode, query).toBe(422);
    }
  });
});

describe('PUT /api/v1/community/me/notices/:id/read', () => {
  it('requires authentication', async () => {
    const { call } = await appWith([noticeRow(1, ME)]);
    const response = await call('PUT', '/community/me/notices/00000000-0000-4000-8000-000000000001/read', false);
    expect(response.statusCode).toBe(401);
  });

  it('marks the caller own notice read and is idempotent', async () => {
    const { call, fake } = await appWith([noticeRow(1, ME)]);
    const url = '/community/me/notices/00000000-0000-4000-8000-000000000001/read';
    const first = await call('PUT', url);
    expect(first.statusCode).toBe(200);
    const body = JSON.parse(first.body) as { id: string; read_at: string };
    expect(body.id).toBe('00000000-0000-4000-8000-000000000001');
    expect(body.read_at).toMatch(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/);
    expect(fake.rows[0]?.read_at).not.toBeNull();
    const second = await call('PUT', url);
    expect(second.statusCode).toBe(200);
    expect((JSON.parse(second.body) as { read_at: string }).read_at).toBe(body.read_at);
  });

  it("404 NOT_FOUND for someone else's notice, and does not change it", async () => {
    const { call, fake } = await appWith([noticeRow(2, OTHER)]);
    const response = await call('PUT', '/community/me/notices/00000000-0000-4000-8000-000000000002/read');
    expect(response.statusCode).toBe(404);
    expect((JSON.parse(response.body) as { error: { code: string } }).error.code).toBe('NOT_FOUND');
    expect(fake.rows[0]?.read_at).toBeNull();
  });

  it('404 NOT_FOUND for an unknown id (same response as another user notice)', async () => {
    const { call } = await appWith([noticeRow(1, ME)]);
    const response = await call('PUT', '/community/me/notices/00000000-0000-4000-8000-0000000000ff/read');
    expect(response.statusCode).toBe(404);
    expect((JSON.parse(response.body) as { error: { code: string } }).error.code).toBe('NOT_FOUND');
  });

  it('422 for a malformed id', async () => {
    const { call } = await appWith([]);
    expect((await call('PUT', '/community/me/notices/not-a-uuid/read')).statusCode).toBe(422);
  });
});

describe('createModerationNotice (called by B5)', () => {
  it('inserts a row for the user with the template key and target, and returns its id', async () => {
    const fake = fakeNoticesClient([]);
    const id = await createModerationNotice(fake.client, {
      userId: ME,
      noticeKey: 'post_hidden',
      targetType: 'post',
      targetId: '33333333-3333-4333-8333-333333333333',
    });
    expect(id).toBe('77777777-7777-4777-8777-777777777777');
    expect(fake.rows[0]).toMatchObject({
      user_id: ME,
      notice_key: 'post_hidden',
      target_type: 'post',
      target_id: '33333333-3333-4333-8333-333333333333',
    });
  });

  it('accepts a notice without a target', async () => {
    const fake = fakeNoticesClient([]);
    await createModerationNotice(fake.client, { userId: ME, noticeKey: 'user_warned' });
    expect(fake.rows[0]).toMatchObject({ target_type: null, target_id: null });
  });

  it('rejects an invalid key or target type without touching the DB', async () => {
    const fake = fakeNoticesClient([]);
    for (const noticeKey of ['', 'Post_Removed', 'post removed', 'a.b.c', 'x'.repeat(65), '本文']) {
      await expect(createModerationNotice(fake.client, { userId: ME, noticeKey }), noticeKey).rejects.toThrow();
    }
    await expect(
      createModerationNotice(fake.client, { userId: ME, noticeKey: 'post_hidden', targetType: 'reporter' as never }),
    ).rejects.toThrow();
    expect(fake.tables).toEqual([]);
  });
});

describe('notice keys', () => {
  it('base keys and reason-suffixed keys are valid; the 64 limit matches the DB check', () => {
    for (const key of NOTICE_BASE_KEYS) expect(isValidNoticeKey(key), key).toBe(true);
    expect(isValidNoticeKey('post_removed.spam')).toBe(true);
    expect(isValidNoticeKey('a'.repeat(64))).toBe(true);
    expect(isValidNoticeKey('a'.repeat(65))).toBe(false);
  });
});
