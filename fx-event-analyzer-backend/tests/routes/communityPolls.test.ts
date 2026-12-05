import type { SupabaseClient } from '@supabase/supabase-js';
import type { FastifyInstance } from 'fastify';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { buildApp } from '../../src/app.js';
import { loadEnv } from '../../src/config/env.js';
import { buildPollResults, pollPublicStatus, resultsVisible } from '../../src/domain/communityPolls.js';

const USER_ID = '11111111-2222-3333-4444-555555555555';
const NO_AUTHOR_USER_ID = '77777777-2222-3333-4444-555555555555';
const OTHER_USER_ID = '99999999-2222-3333-4444-555555555555';
const AUTHOR_ID = 'aaaaaaaa-0000-4000-8000-000000000001';
const OTHER_AUTHOR_ID = 'aaaaaaaa-0000-4000-8000-000000000002';

vi.mock('../../src/auth/jwt.js', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../../src/auth/jwt.js')>();
  return {
    ...actual,
    verifySupabaseJwt: vi.fn((token: string | undefined) =>
      Promise.resolve(
        token === 'jwt-token'
          ? { ok: true, payload: { sub: '11111111-2222-3333-4444-555555555555', exp: 9_999_999_999 } }
          : token === 'no-author-token'
            ? { ok: true, payload: { sub: '77777777-2222-3333-4444-555555555555', exp: 9_999_999_999 } }
            : { ok: false, reason: 'missing' },
      ),
    ),
  };
});

const HOUR = 3_600_000;
const iso = (offsetMs: number) => new Date(Date.now() + offsetMs).toISOString();

const POLL_OPEN = '10000000-0000-4000-8000-000000000001';
const POLL_CLOSED_BY_TIME = '10000000-0000-4000-8000-000000000002';
const POLL_CLOSED_ROW = '10000000-0000-4000-8000-000000000003';
const POLL_DRAFT = '10000000-0000-4000-8000-000000000004';
const POLL_HIDDEN = '10000000-0000-4000-8000-000000000005';
const POLL_FUTURE = '10000000-0000-4000-8000-000000000006';
const MISSING = '10000000-0000-4000-8000-0000000000ff';

const opt = (n: number, poll: string) => `20000000-0000-4000-8000-${poll.slice(-3)}00000000${n}`;

function poll(id: string, status: string, opens: number, closes: number) {
  return {
    id,
    kind: 'official',
    question: `Q ${id.slice(-3)}`,
    status,
    event_id: null,
    opens_at: iso(opens),
    closes_at: iso(closes),
  };
}

interface Db {
  polls: ReturnType<typeof poll>[];
  poll_options: { id: string; poll_id: string; label: string; position: number }[];
  poll_votes: { id: string; poll_id: string; voter_id: string; option_id: string }[];
  community_authors: {
    id: string;
    user_id: string;
    display_name: string;
    status: string;
    terms_version: number | null;
    terms_accepted_at: string | null;
  }[];
}

const author = (id: string, user_id: string, status = 'active') => ({
  id,
  user_id,
  display_name: 'Trader 1',
  status,
  terms_version: null,
  terms_accepted_at: null,
});

function baseDb(): Db {
  const polls = [
    poll(POLL_OPEN, 'open', -HOUR, HOUR),
    poll(POLL_CLOSED_BY_TIME, 'open', -2 * HOUR, -HOUR),
    poll(POLL_CLOSED_ROW, 'closed', -3 * HOUR, -2 * HOUR),
    poll(POLL_DRAFT, 'draft', -HOUR, HOUR),
    poll(POLL_HIDDEN, 'hidden', -HOUR, HOUR),
    poll(POLL_FUTURE, 'open', HOUR, 2 * HOUR),
  ];
  return {
    polls,
    poll_options: polls.flatMap((p) => [
      { id: opt(1, p.id), poll_id: p.id, label: 'Up', position: 0 },
      { id: opt(2, p.id), poll_id: p.id, label: 'Down', position: 1 },
    ]),
    poll_votes: [],
    community_authors: [author(AUTHOR_ID, USER_ID), author(OTHER_AUTHOR_ID, OTHER_USER_ID)],
  };
}

function addVotes(db: Db, pollId: string, option: 1 | 2, n: number, voter = 'other') {
  for (let i = 0; i < n; i += 1) {
    db.poll_votes.push({
      id: `v-${pollId}-${option}-${i}-${voter}`,
      poll_id: pollId,
      voter_id: voter === 'other' ? `other-${option}-${i}` : voter,
      option_id: opt(option, pollId),
    });
  }
}

/** In-memory stand-in for exactly the supabase-js calls communityPollsRepository makes. */
function fakeDb(db: Db, log: { selectedVoteColumns: string[] }): SupabaseClient {
  const from = (table: keyof Db) => {
    let rows: Record<string, unknown>[] = db[table];
    let head = false;
    const chain: Record<string, unknown> = {
      select: (cols: string, opts?: { head?: boolean }) => {
        head = opts?.head === true;
        if (table === 'poll_votes') log.selectedVoteColumns.push(cols);
        return chain;
      },
      eq: (c: string, v: unknown) => {
        rows = rows.filter((r) => r[c] === v);
        return chain;
      },
      in: (c: string, vs: unknown[]) => {
        rows = rows.filter((r) => vs.includes(r[c]));
        return chain;
      },
      order: (c: string, o: { ascending?: boolean } = {}) => {
        const d = o.ascending === false ? -1 : 1;
        rows = [...rows].sort((a, b) => (String(a[c]) < String(b[c]) ? -d : String(a[c]) > String(b[c]) ? d : 0));
        return chain;
      },
      maybeSingle: () => Promise.resolve({ data: rows[0] ?? null, error: null }),
      // ensureAuthor(): upsert on user_id with ignoreDuplicates (an existing row is left untouched).
      upsert: (row: { user_id: string; display_name: string }) => {
        if (!db.community_authors.some((a) => a.user_id === row.user_id)) {
          db.community_authors.push({ ...author(`new-author-${db.community_authors.length}`, row.user_id), ...row });
        }
        return Promise.resolve({ error: null });
      },
      insert: (row: Record<string, string>) => {
        if (db.poll_votes.some((v) => v.poll_id === row.poll_id && v.voter_id === row.voter_id)) {
          return Promise.resolve({ error: { code: '23505', message: 'duplicate' } });
        }
        if (!db.poll_options.some((o) => o.poll_id === row.poll_id && o.id === row.option_id)) {
          return Promise.resolve({ error: { code: '23503', message: 'fk' } });
        }
        db.poll_votes.push({
          id: `new-${db.poll_votes.length}`,
          ...row,
        } as Db['poll_votes'][number]);
        return Promise.resolve({ error: null });
      },
      then: (ok: (r: unknown) => unknown) =>
        Promise.resolve(ok(head ? { data: null, error: null, count: rows.length } : { data: rows, error: null })),
    };
    return chain;
  };
  return { from } as unknown as SupabaseClient;
}

describe('community polls domain', () => {
  const now = new Date();
  it('derives the public state from row status and time', () => {
    const t = (status: 'draft' | 'open' | 'closed' | 'hidden', o: number, c: number) =>
      pollPublicStatus({ status, opens_at: iso(o), closes_at: iso(c) }, now);
    expect(t('open', -HOUR, HOUR)).toBe('open');
    expect(t('open', -2 * HOUR, -HOUR)).toBe('closed');
    expect(t('closed', -2 * HOUR, HOUR)).toBe('closed');
    expect(t('open', HOUR, 2 * HOUR)).toBeNull();
    expect(t('draft', -HOUR, HOUR)).toBeNull();
    expect(t('hidden', -HOUR, HOUR)).toBeNull();
  });
  it('shows results only after voting or when closed', () => {
    expect(resultsVisible('open', false)).toBe(false);
    expect(resultsVisible('open', true)).toBe(true);
    expect(resultsVisible('closed', false)).toBe(true);
  });
  it('small sample (< 10 votes) has counts and no percentages; threshold is exactly 10', () => {
    const small = buildPollResults([
      { option_id: 'a', votes: 6 },
      { option_id: 'b', votes: 3 },
    ]);
    expect(small).toEqual({
      total_votes: 9,
      small_sample: true,
      options: [
        { option_id: 'a', votes: 6, percentage: null },
        { option_id: 'b', votes: 3, percentage: null },
      ],
    });
    const enough = buildPollResults([
      { option_id: 'a', votes: 7 },
      { option_id: 'b', votes: 3 },
    ]);
    expect(enough.small_sample).toBe(false);
    expect(enough.options.map((o) => o.percentage)).toEqual([70, 30]);
    expect(buildPollResults([{ option_id: 'a', votes: 0 }]).options[0]?.percentage).toBeNull();
  });
});

describe('community polls routes', () => {
  let app: FastifyInstance | undefined;
  afterEach(async () => {
    await app?.close();
    app = undefined;
  });

  async function call(
    db: Db,
    method: 'GET' | 'POST',
    url: string,
    payload?: unknown,
    token: string | null = 'jwt-token',
  ) {
    const log = { selectedVoteColumns: [] as string[] };
    app = buildApp({
      env: loadEnv({ SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_SERVICE_ROLE_KEY: 'k' }),
      supabase: fakeDb(db, log),
      logger: false,
    });
    await app.ready();
    const response = await app.inject({
      method,
      url: `/api/v1${url}`,
      headers: {
        ...(token ? { authorization: `Bearer ${token}` } : {}),
        ...(payload !== undefined ? { 'content-type': 'application/json' } : {}),
      },
      ...(payload !== undefined ? { payload: JSON.stringify(payload) } : {}),
    });
    return { response, body: response.json<Body>(), log };
  }

  describe('state 1: open, not voted', () => {
    it('GET returns options only: no results, my_option_id null', async () => {
      const db = baseDb();
      addVotes(db, POLL_OPEN, 1, 25);
      const { response, body } = await call(db, 'GET', `/community/polls/${POLL_OPEN}`);
      expect(response.statusCode).toBe(200);
      expect(body.status).toBe('open');
      expect(body.results_visible).toBe(false);
      expect(body.my_option_id).toBeNull();
      expect('results' in body).toBe(false);
      expect(body.options).toHaveLength(2);
      expect(JSON.stringify(body)).not.toMatch(/voter|percentage|votes/);
    });
    it('POST vote records it and returns 201 with my_option_id and results', async () => {
      const db = baseDb();
      const { response, body } = await call(db, 'POST', `/community/polls/${POLL_OPEN}/vote`, {
        option_id: opt(1, POLL_OPEN),
      });
      expect(response.statusCode).toBe(201);
      expect(body.my_option_id).toBe(opt(1, POLL_OPEN));
      expect(body.results_visible).toBe(true);
      expect(body.results.total_votes).toBe(1);
      expect(db.poll_votes).toHaveLength(1);
      expect(db.poll_votes[0]?.voter_id).toBe(AUTHOR_ID);
    });
  });

  describe('state 2: open, voted', () => {
    it('GET returns my_option_id; fewer than 10 votes: counts only, no percentages', async () => {
      const db = baseDb();
      addVotes(db, POLL_OPEN, 1, 3);
      addVotes(db, POLL_OPEN, 2, 1, AUTHOR_ID);
      const { body } = await call(db, 'GET', `/community/polls/${POLL_OPEN}`);
      expect(body.results_visible).toBe(true);
      expect(body.my_option_id).toBe(opt(2, POLL_OPEN));
      expect(body.results.small_sample).toBe(true);
      expect(body.results.total_votes).toBe(4);
      expect(body.results.options.map((o: ResOpt) => [o.votes, o.percentage])).toEqual([
        [3, null],
        [1, null],
      ]);
    });
    it('GET with 10 or more votes returns percentages', async () => {
      const db = baseDb();
      addVotes(db, POLL_OPEN, 1, 7);
      addVotes(db, POLL_OPEN, 2, 3, 'other');
      addVotes(db, POLL_OPEN, 2, 0);
      db.poll_votes.push({ id: 'mine', poll_id: POLL_OPEN, voter_id: AUTHOR_ID, option_id: opt(1, POLL_OPEN) });
      const { body } = await call(db, 'GET', `/community/polls/${POLL_OPEN}`);
      expect(body.results.total_votes).toBe(11);
      expect(body.results.small_sample).toBe(false);
      expect(body.results.options.map((o: ResOpt) => o.percentage)).toEqual([72.7, 27.3]);
    });
    it('POST vote again is 409 CONFLICT (ALREADY_VOTED) and stores nothing', async () => {
      const db = baseDb();
      addVotes(db, POLL_OPEN, 1, 1, AUTHOR_ID);
      const { response, body } = await call(db, 'POST', `/community/polls/${POLL_OPEN}/vote`, {
        option_id: opt(2, POLL_OPEN),
      });
      expect(response.statusCode).toBe(409);
      expect(body.error.code).toBe('CONFLICT');
      expect(body.error.reason).toBe('ALREADY_VOTED');
      expect(db.poll_votes).toHaveLength(1);
    });
    it("does not expose other people's votes or ids", async () => {
      const db = baseDb();
      addVotes(db, POLL_OPEN, 1, 12);
      addVotes(db, POLL_OPEN, 2, 1, AUTHOR_ID);
      const { body, log } = await call(db, 'GET', `/community/polls/${POLL_OPEN}`);
      expect(JSON.stringify(body)).not.toContain('other-');
      expect(JSON.stringify(body)).not.toContain(AUTHOR_ID);
      expect(log.selectedVoteColumns.filter((c) => c.includes('voter_id'))).toEqual([]);
    });
  });

  describe('state 3: closed', () => {
    it.each([POLL_CLOSED_BY_TIME, POLL_CLOSED_ROW])('GET shows final results to a non-voter (%s)', async (id) => {
      const db = baseDb();
      addVotes(db, id, 1, 4);
      const { body } = await call(db, 'GET', `/community/polls/${id}`);
      expect(body.status).toBe('closed');
      expect(body.results_visible).toBe(true);
      expect(body.my_option_id).toBeNull();
      expect(body.results.total_votes).toBe(4);
      expect(body.results.options[0]?.percentage).toBeNull();
    });
    it('GET shows my_option_id when I voted', async () => {
      const db = baseDb();
      addVotes(db, POLL_CLOSED_ROW, 2, 1, AUTHOR_ID);
      const { body } = await call(db, 'GET', `/community/polls/${POLL_CLOSED_ROW}`);
      expect(body.my_option_id).toBe(opt(2, POLL_CLOSED_ROW));
    });
    it.each([POLL_CLOSED_BY_TIME, POLL_CLOSED_ROW])('POST vote is 409 with reason POLL_CLOSED (%s)', async (id) => {
      const db = baseDb();
      const { response, body } = await call(db, 'POST', `/community/polls/${id}/vote`, { option_id: opt(1, id) });
      expect(response.statusCode).toBe(409);
      expect(body.error.code).toBe('CONFLICT');
      expect(body.error.reason).toBe('POLL_CLOSED');
      expect(db.poll_votes).toHaveLength(0);
    });
  });

  describe('state 4: no active poll / not found', () => {
    it('GET ?status=open is empty when nothing is open (no counts, no percentages)', async () => {
      const db = baseDb();
      db.polls = db.polls.filter((p) => p.id !== POLL_OPEN);
      const { response, body } = await call(db, 'GET', '/community/polls?status=open');
      expect(response.statusCode).toBe(200);
      expect(body).toEqual({ data: [] });
    });
    it('GET list: open returns only open polls; closed returns closed (by row or by time); default is open', async () => {
      const db = baseDb();
      const open = await call(db, 'GET', '/community/polls?status=open');
      expect(open.body.data.map((p: PollJson) => p.id)).toEqual([POLL_OPEN]);
      expect(open.body.data[0]?.results_visible).toBe(false);
      const dflt = await call(db, 'GET', '/community/polls');
      expect(dflt.body.data.map((p: PollJson) => p.id)).toEqual([POLL_OPEN]);
      const closed = await call(db, 'GET', '/community/polls?status=closed');
      expect(closed.body.data.map((p: PollJson) => p.id)).toEqual([POLL_CLOSED_BY_TIME, POLL_CLOSED_ROW]);
      expect(closed.body.data.every((p: PollJson) => p.results_visible === true)).toBe(true);
    });
    it('GET list: an open poll shows results only to a user who already voted', async () => {
      const db = baseDb();
      addVotes(db, POLL_OPEN, 1, 5);
      const anon = await call(db, 'GET', '/community/polls?status=open');
      expect('results' in (anon.body.data[0] ?? {})).toBe(false);
      addVotes(db, POLL_OPEN, 2, 1, AUTHOR_ID);
      const voted = await call(db, 'GET', '/community/polls?status=open');
      expect(voted.body.data[0]?.results_visible).toBe(true);
    });
    it('GET list rejects an unknown status with 422', async () => {
      const { response } = await call(baseDb(), 'GET', '/community/polls?status=draft');
      expect(response.statusCode).toBe(422);
    });
    it.each([MISSING, POLL_DRAFT, POLL_HIDDEN, POLL_FUTURE, 'not-a-uuid'])(
      'GET and POST on %s are 404 NOT_FOUND',
      async (id) => {
        const db = baseDb();
        const got = await call(db, 'GET', `/community/polls/${id}`);
        expect(got.response.statusCode).toBe(404);
        expect(got.body.error.code).toBe('NOT_FOUND');
        const posted = await call(db, 'POST', `/community/polls/${id}/vote`, { option_id: opt(1, POLL_OPEN) });
        expect(posted.response.statusCode).toBe(404);
        expect(db.poll_votes).toHaveLength(0);
      },
    );
  });

  describe('vote validation and auth', () => {
    it('option of another poll is 404; unknown / malformed body is rejected', async () => {
      const db = baseDb();
      const other = await call(db, 'POST', `/community/polls/${POLL_OPEN}/vote`, {
        option_id: opt(1, POLL_CLOSED_ROW),
      });
      expect(other.response.statusCode).toBe(404);
      const missing = await call(db, 'POST', `/community/polls/${POLL_OPEN}/vote`, { option_id: MISSING });
      expect(missing.response.statusCode).toBe(404);
      const extra = await call(db, 'POST', `/community/polls/${POLL_OPEN}/vote`, {
        option_id: opt(1, POLL_OPEN),
        user_id: 'x',
      });
      expect(extra.response.statusCode).toBe(422);
      const bad = await call(db, 'POST', `/community/polls/${POLL_OPEN}/vote`, { option_id: 'nope' });
      expect(bad.response.statusCode).toBe(422);
      expect(db.poll_votes).toHaveLength(0);
    });
    it('requires authentication on all three endpoints', async () => {
      const db = baseDb();
      expect((await call(db, 'GET', '/community/polls', undefined, null)).response.statusCode).toBe(401);
      expect((await call(db, 'GET', `/community/polls/${POLL_OPEN}`, undefined, null)).response.statusCode).toBe(401);
      const post = await call(db, 'POST', `/community/polls/${POLL_OPEN}/vote`, { option_id: opt(1, POLL_OPEN) }, null);
      expect(post.response.statusCode).toBe(401);
      expect(db.poll_votes).toHaveLength(0);
    });
    it('plan A: a user without an author row can read without creating one, then vote (201) and gets a terms-less row', async () => {
      const db = baseDb();
      const read = await call(db, 'GET', `/community/polls/${POLL_OPEN}`, undefined, 'no-author-token');
      expect(read.response.statusCode).toBe(200);
      expect(read.body.my_option_id).toBeNull();
      expect(db.community_authors).toHaveLength(2);
      const vote = await call(
        db,
        'POST',
        `/community/polls/${POLL_OPEN}/vote`,
        { option_id: opt(1, POLL_OPEN) },
        'no-author-token',
      );
      expect(vote.response.statusCode).toBe(201);
      expect(vote.body.my_option_id).toBe(opt(1, POLL_OPEN));
      const created = db.community_authors.find((a) => a.user_id === NO_AUTHOR_USER_ID);
      expect(created).toBeDefined();
      expect(created?.terms_version).toBeNull();
      expect(created?.terms_accepted_at).toBeNull();
      expect(created?.status).toBe('active');
      expect(created?.display_name.length).toBeGreaterThan(0);
      expect(db.poll_votes).toHaveLength(1);
      expect(db.poll_votes[0]?.voter_id).toBe(created?.id);
    });
    it('plan A: an existing author who has not accepted the terms can vote (no terms check)', async () => {
      const db = baseDb();
      expect(db.community_authors[0]?.terms_version).toBeNull();
      const { response } = await call(db, 'POST', `/community/polls/${POLL_OPEN}/vote`, {
        option_id: opt(1, POLL_OPEN),
      });
      expect(response.statusCode).toBe(201);
      expect(db.poll_votes).toHaveLength(1);
    });
    it('a muted author can vote (201) and the vote is stored', async () => {
      const db = baseDb();
      db.community_authors[0] = author(AUTHOR_ID, USER_ID, 'muted');
      const { response } = await call(db, 'POST', `/community/polls/${POLL_OPEN}/vote`, {
        option_id: opt(1, POLL_OPEN),
      });
      expect(response.statusCode).toBe(201);
      expect(db.poll_votes).toHaveLength(1);
    });
    it.each(['suspended', 'banned'])(
      'plan A: a %s author gets 403 ACCOUNT_RESTRICTED and nothing is stored',
      async (status) => {
        const db = baseDb();
        db.community_authors[0] = author(AUTHOR_ID, USER_ID, status);
        const { response, body } = await call(db, 'POST', `/community/polls/${POLL_OPEN}/vote`, {
          option_id: opt(1, POLL_OPEN),
        });
        expect(response.statusCode).toBe(403);
        expect(body.error.code).toBe('FORBIDDEN');
        expect(body.error.reason).toBe('ACCOUNT_RESTRICTED');
        expect(db.poll_votes).toHaveLength(0);
      },
    );
    it('plan A: a vote on a missing poll does not create an author row', async () => {
      const db = baseDb();
      const { response } = await call(
        db,
        'POST',
        `/community/polls/${MISSING}/vote`,
        { option_id: opt(1, POLL_OPEN) },
        'no-author-token',
      );
      expect(response.statusCode).toBe(404);
      expect(db.community_authors).toHaveLength(2);
    });
  });
});

interface ResOpt {
  votes: number;
  percentage: number | null;
}
interface PollJson {
  results?: unknown;
  id: string;
  results_visible: boolean;
}
interface Body {
  id: string;
  status: string;
  options: unknown[];
  results_visible: boolean;
  my_option_id: string | null;
  results: { total_votes: number; small_sample: boolean; options: ResOpt[] };
  data: PollJson[];
  error: { code: string; reason?: string };
}
