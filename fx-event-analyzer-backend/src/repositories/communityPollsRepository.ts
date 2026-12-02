import type { SupabaseClient } from '@supabase/supabase-js';
import type { PollRowStatus } from '../domain/communityPolls.js';
import { ApiError } from '../errors/ApiError.js';

export interface PollRow {
  id: string;
  kind: string;
  question: string;
  status: PollRowStatus;
  event_id: string | null;
  opens_at: string;
  closes_at: string;
}

export interface PollOptionRow {
  id: string;
  poll_id: string;
  label: string;
  position: number;
}

const POLL_COLUMNS = 'id, kind, question, status, event_id, opens_at, closes_at';
export const POLLS_LIST_LIMIT = 20;

const UNIQUE_VIOLATION = '23505';
const FOREIGN_KEY_VIOLATION = '23503';

/** community_authors.id of the user, or null when the user has no author row yet. */
export async function findAuthorId(supabase: SupabaseClient, userId: string): Promise<string | null> {
  const { data, error } = await supabase
    .from('community_authors')
    .select('id')
    .eq('user_id', userId)
    .maybeSingle<{ id: string }>();
  if (error) throw error;
  return data?.id ?? null;
}

/** Polls that can be public (open or closed rows); the caller applies the time rules. Latest close first. */
export async function listPublicPollRows(supabase: SupabaseClient): Promise<PollRow[]> {
  const { data, error } = await supabase
    .from('polls')
    .select(POLL_COLUMNS)
    .in('status', ['open', 'closed'])
    .order('closes_at', { ascending: false })
    .order('id', { ascending: true });
  if (error) throw error;
  return data ?? [];
}

export async function findPollRow(supabase: SupabaseClient, pollId: string): Promise<PollRow | null> {
  const { data, error } = await supabase.from('polls').select(POLL_COLUMNS).eq('id', pollId).maybeSingle<PollRow>();
  if (error) throw error;
  return data ?? null;
}

export async function listOptions(supabase: SupabaseClient, pollIds: string[]): Promise<PollOptionRow[]> {
  if (pollIds.length === 0) return [];
  const { data, error } = await supabase
    .from('poll_options')
    .select('id, poll_id, label, position')
    .in('poll_id', pollIds)
    .order('position', { ascending: true });
  if (error) throw error;
  return data ?? [];
}

/** The author's own votes: poll_id → option_id. Other people's votes are never read. */
export async function listMyVotes(
  supabase: SupabaseClient,
  authorId: string,
  pollIds: string[],
): Promise<Map<string, string>> {
  const result = new Map<string, string>();
  if (pollIds.length === 0) return result;
  const { data, error } = await supabase
    .from('poll_votes')
    .select('poll_id, option_id')
    .eq('voter_id', authorId)
    .in('poll_id', pollIds);
  if (error) throw error;
  for (const row of (data ?? []) as { poll_id: string; option_id: string }[]) {
    result.set(row.poll_id, row.option_id);
  }
  return result;
}

/**
 * Vote counts per option (aggregate only; voter ids are not selected). One
 * exact head-count per option so the PostgREST row cap cannot truncate it.
 */
export async function countVotesByOption(
  supabase: SupabaseClient,
  pollId: string,
  optionIds: string[],
): Promise<{ option_id: string; votes: number }[]> {
  return Promise.all(
    optionIds.map(async (optionId) => {
      const { count, error } = await supabase
        .from('poll_votes')
        .select('id', { count: 'exact', head: true })
        .eq('poll_id', pollId)
        .eq('option_id', optionId);
      if (error) throw error;
      return { option_id: optionId, votes: count ?? 0 };
    }),
  );
}

/**
 * Records the vote. The (poll_id, voter_id) unique constraint makes a second
 * vote a 409 CONFLICT (reason ALREADY_VOTED), even for concurrent requests;
 * the composite FK (poll_id, option_id) rejects an option of another poll (404).
 */
export async function insertVote(
  supabase: SupabaseClient,
  pollId: string,
  authorId: string,
  optionId: string,
): Promise<void> {
  const { error } = await supabase
    .from('poll_votes')
    .insert({ poll_id: pollId, voter_id: authorId, option_id: optionId });
  if (!error) return;
  if (error.code === UNIQUE_VIOLATION) {
    throw new ApiError('CONFLICT', 'You have already voted in this poll.', { reason: 'ALREADY_VOTED' });
  }
  if (error.code === FOREIGN_KEY_VIOLATION) {
    throw ApiError.notFound('Poll option not found.');
  }
  throw error;
}
