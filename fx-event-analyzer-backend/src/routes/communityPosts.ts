import type { FastifyInstance } from 'fastify';
import { checkCommunityContent, requireCommunityWriter } from '../authorization/community.js';
import {
  focusBandProblem,
  generateDisplayName,
  normalizeDecimalString,
  pageOf,
  decodeCursor,
  toCommunityPostItem,
  toIso,
  type CommunityPostRow,
} from '../domain/communityPosts.js';
import { predictionRejection } from '../domain/communityPredictions.js';
import { ApiError } from '../errors/ApiError.js';
import { decodeRecommendedCursor, pageRecommended, rankRecommended } from '../domain/communityFollows.js';
import { registerCommunityCommentRoutes } from './communityComments.js';
import { registerCommunityFollowRoutes, viewerFlagsFor } from './communityFollows.js';
import { listFollowedAuthors, listRecommendedCandidates } from '../repositories/communityFollowsRepository.js';
import { registerCommunityReactionRoutes } from './communityReactions.js';
import {
  ensureAuthor,
  eventExists,
  editFocusBand,
  editPost,
  fxPairExists,
  getAuthorByUserId,
  getFxPairSymbol,
  getLatestTermsVersion,
  getPostById,
  getPredictionEventFacts,
  insertPost,
  listBlockedAuthorIds,
  listPosts,
  setAuthorBio,
  setAuthorDisplayName,
  setAuthorTerms,
  softDeletePost,
  type CommunityAuthorRow,
} from '../repositories/communityPostsRepository.js';
import {
  acceptTermsBodySchema,
  communityIdParamsSchema,
  createPostBodySchema,
  editPostBodySchema,
  listPostsQuerySchema,
  putMeBodySchema,
} from '../schemas/communityPosts.js';

function toMeResponse(author: CommunityAuthorRow, latestTermsVersion: number | null) {
  return {
    id: author.id,
    handle: author.handle,
    display_name: author.display_name,
    bio: author.bio ?? null,
    status: author.status,
    terms_version: author.terms_version,
    terms_accepted_at: author.terms_accepted_at === null ? null : toIso(author.terms_accepted_at),
    latest_terms_version: latestTermsVersion,
  };
}

/** The band as it is stored (trailing zeros stripped), or a 422 FOCUS_BAND_INVALID / FOCUS_BAND_OUT_OF_RANGE. */
function validatedFocusBand(band: { low: string; high: string }, symbol: string | null) {
  const problem = focusBandProblem(band, symbol);
  if (problem !== null) {
    throw new ApiError('VALIDATION_ERROR', 'focus_price_band is not acceptable for this pair.', { reason: problem });
  }
  return { low: normalizeDecimalString(band.low), high: normalizeDecimalString(band.high) };
}

/**
 * 『みんなの分析』posts, own profile and terms (B2a). All routes require a valid JWT (registered inside /api/v1).
 * Write routes that create new content (POST /community/posts, PATCH /community/posts/:id) call
 * requireCommunityWriter() BEFORE any side effect; their class is recorded in src/domain/communityRouteClasses.ts.
 * No price / chart data in any response (attachments is always []).
 */
export function registerCommunityPostRoutes(app: FastifyInstance): void {
  /** One viewer-shaped post item (a frame, a full item, or null = 404 for someone else's held post). */
  async function postItemFor(row: CommunityPostRow, userId: string, viewerAuthorId: string | null) {
    const flags = await viewerFlagsFor(app, userId, [row]);
    return toCommunityPostItem(row, viewerAuthorId, flags);
  }

  // ----- profile and terms -------------------------------------------------

  app.get('/community/me', async (request) => {
    const author = await getAuthorByUserId(app.supabase, request.user!.id);
    if (author === null) throw ApiError.notFound('Community profile not found.');
    return toMeResponse(author, await getLatestTermsVersion(app.supabase));
  });

  app.put('/community/me', async (request) => {
    const userId = request.user!.id;
    const body = putMeBodySchema.parse(request.body);
    // An empty bio clears it.
    const bio = body.bio === undefined ? undefined : body.bio === null || body.bio === '' ? null : body.bio;
    // The display name and the bio go through the content filter (B5): never published as a held text, so a hit is a 422.
    await checkCommunityContent({
      operation: 'profile.display_name',
      userId,
      author: await getAuthorByUserId(app.supabase, userId),
      supabase: app.supabase,
      texts: [body.display_name, bio].filter((text): text is string => typeof text === 'string'),
      requestId: request.id,
    });
    let author = await ensureAuthor(app.supabase, userId, generateDisplayName());
    if (body.display_name !== undefined) author = await setAuthorDisplayName(app.supabase, userId, body.display_name);
    if (bio !== undefined) author = await setAuthorBio(app.supabase, userId, bio);
    return toMeResponse(author, await getLatestTermsVersion(app.supabase));
  });

  app.post('/community/terms/accept', async (request) => {
    const userId = request.user!.id;
    const body = acceptTermsBodySchema.parse(request.body);
    const latest = await getLatestTermsVersion(app.supabase);
    if (latest !== null && body.version !== latest) {
      throw new ApiError('VALIDATION_ERROR', 'Unknown terms version.', { reason: 'TERMS_VERSION_MISMATCH' });
    }
    await ensureAuthor(app.supabase, userId, generateDisplayName());
    const author = await setAuthorTerms(app.supabase, userId, body.version);
    return toMeResponse(author, latest);
  });

  // ----- posts -------------------------------------------------------------

  app.get('/community/posts', async (request) => {
    const userId = request.user!.id;
    const query = listPostsQuerySchema.parse(request.query);
    const kind = query.kind === undefined ? undefined : query.kind === 'analysis' ? 'ANALYSIS' : 'PREDICTION';
    const author = await getAuthorByUserId(app.supabase, userId);
    const excludeAuthorIds = await listBlockedAuthorIds(app.supabase, userId);

    let rows: CommunityPostRow[];
    let nextCursor: string | null;
    if (query.feed === 'recommended') {
      if (!app.env.COMMUNITY_RECOMMENDED_ENABLED) {
        throw new ApiError('VALIDATION_ERROR', 'This feed is not available right now.', { reason: 'FEED_DISABLED' });
      }
      // Scored at one fixed instant per feed session (the cursor carries it), so pages do not reshuffle.
      const cursor = query.cursor === undefined ? null : decodeRecommendedCursor(query.cursor);
      const now = cursor === null ? new Date() : new Date(cursor.asOf);
      const candidates = await listRecommendedCandidates(app.supabase, {
        viewerAuthorId: author?.id ?? null,
        excludeAuthorIds,
        now,
      });
      const ranked = rankRecommended(
        candidates.filter(
          (row) =>
            (query.fx_pair_id === undefined || row.fx_pair_id === query.fx_pair_id) &&
            (query.event_id === undefined || row.event_id === query.event_id) &&
            (kind === undefined || row.kind === kind),
        ),
        now,
      );
      ({ items: rows, nextCursor } = pageRecommended(ranked, cursor?.offset ?? 0, query.limit, now.toISOString()));
    } else {
      let onlyAuthorIds: string[] | undefined;
      if (query.feed === 'following') {
        if (!app.env.COMMUNITY_FOLLOW_ENABLED) {
          throw new ApiError('VALIDATION_ERROR', 'This feed is not available right now.', { reason: 'FEED_DISABLED' });
        }
        onlyAuthorIds = (await listFollowedAuthors(app.supabase, userId))
          .map((followed) => followed.id)
          .filter((id) => !excludeAuthorIds.includes(id));
      }
      const listed = await listPosts(app.supabase, {
        viewerAuthorId: author?.id ?? null,
        excludeAuthorIds,
        onlyAuthorIds,
        fxPairId: query.fx_pair_id,
        eventId: query.event_id,
        kind,
        cursor: query.cursor === undefined ? undefined : (decodeCursor(query.cursor) ?? undefined),
        limit: query.limit,
      });
      const page = pageOf(listed, query.limit);
      rows = page.items;
      nextCursor = page.nextCursor;
    }
    const flags = await viewerFlagsFor(app, userId, rows);
    return {
      items: rows.map((row) => toCommunityPostItem(row, author?.id ?? null, flags)).filter((item) => item !== null),
      next_cursor: nextCursor,
    };
  });

  app.post('/community/posts', async (request, reply) => {
    const userId = request.user!.id;
    // Guard first: a retried request is evaluated again, before any side effect.
    const author = await requireCommunityWriter(app.supabase, userId, 'post.create', request.id);
    const body = createPostBodySchema.parse(request.body);
    const decision = await checkCommunityContent({
      operation: 'post.create',
      userId,
      author,
      supabase: app.supabase,
      texts: [body.title, body.body],
      requestId: request.id,
    });
    if (body.fx_pair_id && !(await fxPairExists(app.supabase, body.fx_pair_id))) {
      throw new ApiError('VALIDATION_ERROR', 'Unknown fx_pair_id.', { reason: 'FX_PAIR_NOT_FOUND' });
    }
    if (body.event_id && !(await eventExists(app.supabase, body.event_id))) {
      throw new ApiError('VALIDATION_ERROR', 'Unknown event_id.', { reason: 'EVENT_NOT_FOUND' });
    }
    const focusPriceBand = body.focus_price_band
      ? validatedFocusBand(body.focus_price_band, await getFxPairSymbol(app.supabase, body.fx_pair_id!))
      : null;
    if (body.prediction !== undefined) {
      if (!app.env.COMMUNITY_PREDICTIONS_ENABLED) {
        throw new ApiError('VALIDATION_ERROR', 'Predictions are not available right now.', {
          reason: 'PREDICTIONS_DISABLED',
        });
      }
      // The schema guarantees event_id is set together with a prediction. Only the prediction part is refused.
      const facts = await getPredictionEventFacts(app.supabase, body.event_id!);
      const rejection =
        facts === null ? null : predictionRejection(facts, new Date(), app.env.COMMUNITY_PREDICTION_DEADLINE_MINUTES);
      if (rejection !== null) {
        throw new ApiError('VALIDATION_ERROR', 'A prediction cannot be recorded for this event.', {
          reason: rejection,
        });
      }
    }
    const postId = await insertPost(app.supabase, {
      authorId: author.id,
      title: body.title,
      body: body.body,
      fxPairId: body.fx_pair_id ?? null,
      eventId: body.event_id ?? null,
      ...(body.prediction === undefined ? {} : { prediction: body.prediction }),
      status: decision.status,
      ...(focusPriceBand === null ? {} : { focusPriceBand }),
    });
    await decision.afterInsert({ type: 'post', id: postId });
    const row = await getPostById(app.supabase, postId);
    if (row === null) throw ApiError.internal();
    reply.status(row.status === 'held' ? 202 : 201);
    return postItemFor(row, userId, author.id);
  });

  app.get('/community/posts/:id', async (request) => {
    const userId = request.user!.id;
    const { id } = communityIdParamsSchema.parse(request.params);
    const author = await getAuthorByUserId(app.supabase, userId);
    const row = await getPostById(app.supabase, id);
    if (row === null) throw ApiError.notFound('Post not found.');
    const blocked = await listBlockedAuthorIds(app.supabase, userId);
    if (blocked.includes(row.author_id)) throw ApiError.notFound('Post not found.');
    const item = await postItemFor(row, userId, author?.id ?? null);
    if (item === null) throw ApiError.notFound('Post not found.');
    return item;
  });

  app.patch('/community/posts/:id', async (request) => {
    const userId = request.user!.id;
    const author = await requireCommunityWriter(app.supabase, userId, 'post.edit', request.id);
    const { id } = communityIdParamsSchema.parse(request.params);
    const body = editPostBodySchema.parse(request.body);
    await checkCommunityContent({
      operation: 'post.edit',
      userId,
      author,
      supabase: app.supabase,
      texts: [body.title, body.body].filter((text): text is string => text !== undefined),
      requestId: request.id,
    });
    if (body.focus_price_band !== undefined) {
      // A band needs the post's pair (for the sane range). Someone else's post / a missing post is a 404 from the SQL checks.
      const current = await getPostById(app.supabase, id);
      if (current === null || current.author_id !== author.id) throw ApiError.notFound('Post not found.');
      if (body.focus_price_band !== null) {
        if (current.fx_pair === null) {
          throw new ApiError('VALIDATION_ERROR', 'focus_price_band needs a post with a currency pair.', {
            reason: 'FOCUS_BAND_REQUIRES_PAIR',
          });
        }
        body.focus_price_band = validatedFocusBand(body.focus_price_band, current.fx_pair.symbol);
      }
    }
    if (body.title !== undefined || body.body !== undefined) {
      await editPost(app.supabase, id, author.id, body);
    }
    if (body.focus_price_band !== undefined) {
      await editFocusBand(app.supabase, id, author.id, body.focus_price_band);
    }
    const row = await getPostById(app.supabase, id);
    if (row === null) throw ApiError.notFound('Post not found.');
    const item = await postItemFor(row, userId, author.id);
    if (item === null) throw ApiError.notFound('Post not found.');
    return item;
  });

  app.delete('/community/posts/:id', async (request, reply) => {
    const { id } = communityIdParamsSchema.parse(request.params);
    const author = await getAuthorByUserId(app.supabase, request.user!.id);
    if (author === null || !(await softDeletePost(app.supabase, id, author.id))) {
      throw ApiError.notFound('Post not found.');
    }
    return reply.status(204).send();
  });

  // ----- comments (B2b) ----------------------------------------------------
  registerCommunityCommentRoutes(app);

  // ----- likes / saves (B2c) -----------------------------------------------
  registerCommunityReactionRoutes(app);

  // ----- follow / unfollow, who I follow ------------------------------------
  registerCommunityFollowRoutes(app);
}
