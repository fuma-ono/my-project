import type { FastifyInstance } from 'fastify';
import {
  buildPollResults,
  pollPublicStatus,
  resultsVisible,
  type PollPublicStatus,
  type PollResults,
} from '../domain/communityPolls.js';
import { generateDisplayName } from '../domain/communityPosts.js';
import { formatIsoSeconds } from '../domain/notifications.js';
import { ApiError } from '../errors/ApiError.js';
import { ensureAuthor } from '../repositories/communityPostsRepository.js';
import {
  countVotesByOption,
  findAuthorId,
  findPollRow,
  insertVote,
  listMyVotes,
  listOptions,
  listPublicPollRows,
  POLLS_LIST_LIMIT,
  type PollOptionRow,
  type PollRow,
} from '../repositories/communityPollsRepository.js';
import { listPollsQuerySchema, pollIdSchema, votePollBodySchema } from '../schemas/communityPolls.js';

interface PollResponse {
  id: string;
  kind: string;
  question: string;
  status: PollPublicStatus;
  event_id: string | null;
  opens_at: string;
  closes_at: string;
  options: { id: string; label: string; position: number }[];
  results_visible: boolean;
  my_option_id: string | null;
  /** Present only when results_visible. Never lists voters. */
  results?: PollResults;
}

async function buildPollResponse(
  app: FastifyInstance,
  poll: PollRow,
  status: PollPublicStatus,
  options: PollOptionRow[],
  myOptionId: string | null,
): Promise<PollResponse> {
  const visible = resultsVisible(status, myOptionId !== null);
  const response: PollResponse = {
    id: poll.id,
    kind: poll.kind,
    question: poll.question,
    status,
    event_id: poll.event_id,
    opens_at: formatIsoSeconds(new Date(poll.opens_at)),
    closes_at: formatIsoSeconds(new Date(poll.closes_at)),
    options: options.map((o) => ({ id: o.id, label: o.label, position: o.position })),
    results_visible: visible,
    my_option_id: myOptionId,
  };
  if (visible) {
    response.results = buildPollResults(
      await countVotesByOption(
        app.supabase,
        poll.id,
        options.map((o) => o.id),
      ),
    );
  }
  return response;
}

async function loadMyVotes(app: FastifyInstance, userId: string, pollIds: string[]): Promise<Map<string, string>> {
  const authorId = await findAuthorId(app.supabase, userId);
  return authorId === null ? new Map() : listMyVotes(app.supabase, authorId, pollIds);
}

/** A malformed id can never exist: 404 (and no uuid-cast error from Postgres). */
function parsePollId(raw: string): string {
  const parsed = pollIdSchema.safeParse(raw);
  if (!parsed.success) throw ApiError.notFound('Poll not found.');
  return parsed.data;
}

/**
 * Tentative plan A (HQ decision, W3): voting does NOT require terms consent and does not go through
 * requireCommunityWriter() (no write-guard hooks, no allow-list). The author row (poll_votes.voter_id) is created
 * lazily by B2's ensureAuthor() (auto display name, terms_version stays NULL). A suspended or banned user is refused
 * with 403 ACCOUNT_RESTRICTED, the reason B2 already uses. active and muted can vote (HQ decision, W4: muted is a
 * posting restriction; voting is not posting).
 * Route class: NOT_STOPPED (communityRouteClasses.ts). Revisit when legal answers whether voting needs terms consent.
 */
async function ensureVoterAuthorId(app: FastifyInstance, userId: string): Promise<string> {
  const author = await ensureAuthor(app.supabase, userId, generateDisplayName());
  if (author.status === 'suspended' || author.status === 'banned') {
    throw new ApiError('FORBIDDEN', 'Your community account is restricted.', { reason: 'ACCOUNT_RESTRICTED' });
  }
  return author.id;
}

/**
 * B3 official polls — GET /community/polls, GET /community/polls/:id,
 * POST /community/polls/:id/vote. Results are visible only after the user
 * voted (or once the poll is closed); fewer than 10 votes → counts only.
 * Polls are created by the operator (SQL until B5's /admin/community/polls).
 */
export function registerCommunityPollRoutes(app: FastifyInstance): void {
  app.get('/community/polls', async (request) => {
    const query = listPollsQuerySchema.parse(request.query);
    const now = new Date();
    const polls = (await listPublicPollRows(app.supabase))
      .map((poll) => ({ poll, status: pollPublicStatus(poll, now) }))
      .filter((p): p is { poll: PollRow; status: PollPublicStatus } => p.status === query.status)
      .slice(0, POLLS_LIST_LIMIT);
    const ids = polls.map((p) => p.poll.id);
    const [options, myVotes] = await Promise.all([
      listOptions(app.supabase, ids),
      loadMyVotes(app, request.user!.id, ids),
    ]);
    const data = await Promise.all(
      polls.map(({ poll, status }) =>
        buildPollResponse(
          app,
          poll,
          status,
          options.filter((o) => o.poll_id === poll.id),
          myVotes.get(poll.id) ?? null,
        ),
      ),
    );
    return { data };
  });

  app.get('/community/polls/:id', async (request) => {
    const pollId = parsePollId((request.params as { id: string }).id);
    const poll = await findPollRow(app.supabase, pollId);
    const status = poll ? pollPublicStatus(poll, new Date()) : null;
    if (!poll || status === null) throw ApiError.notFound('Poll not found.');
    const [options, myVotes] = await Promise.all([
      listOptions(app.supabase, [pollId]),
      loadMyVotes(app, request.user!.id, [pollId]),
    ]);
    return buildPollResponse(app, poll, status, options, myVotes.get(pollId) ?? null);
  });

  app.post('/community/polls/:id/vote', async (request, reply) => {
    const pollId = parsePollId((request.params as { id: string }).id);
    const body = votePollBodySchema.parse(request.body);
    const poll = await findPollRow(app.supabase, pollId);
    const status = poll ? pollPublicStatus(poll, new Date()) : null;
    if (!poll || status === null) throw ApiError.notFound('Poll not found.');
    if (status === 'closed') {
      throw new ApiError('CONFLICT', 'This poll is closed.', { reason: 'POLL_CLOSED' });
    }
    const options = await listOptions(app.supabase, [pollId]);
    if (!options.some((o) => o.id === body.option_id)) throw ApiError.notFound('Poll option not found.');

    const authorId = await ensureVoterAuthorId(app, request.user!.id);
    await insertVote(app.supabase, pollId, authorId, body.option_id);

    reply.status(201);
    return buildPollResponse(app, poll, status, options, body.option_id);
  });
}
