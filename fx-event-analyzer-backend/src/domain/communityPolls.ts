/**
 * Official polls (B3): pure rules for the state of a poll and for what the
 * API may show of its results. No I/O here.
 */

/** Fewer votes than this → counts only, no percentages (K7 default; a setting, not a DDL value). */
export const POLL_MIN_VOTES_FOR_PERCENTAGE = 10;

export type PollRowStatus = 'draft' | 'open' | 'closed' | 'hidden';

/** What the client sees: a poll is `open` while it accepts votes, otherwise `closed`. */
export type PollPublicStatus = 'open' | 'closed';

export interface PollTiming {
  status: PollRowStatus;
  opens_at: string;
  closes_at: string;
}

/**
 * The public state of a poll at `now`, or null when it must not be visible
 * (draft, hidden, or not yet opened). A row with status `open` whose
 * `closes_at` has passed is `closed` (no job needs to flip the column).
 */
export function pollPublicStatus(poll: PollTiming, now: Date): PollPublicStatus | null {
  if (poll.status === 'closed') return 'closed';
  if (poll.status !== 'open') return null;
  const t = now.getTime();
  if (t < Date.parse(poll.opens_at)) return null;
  if (t >= Date.parse(poll.closes_at)) return 'closed';
  return 'open';
}

/** Results are shown after the user voted, or once the poll is closed. */
export function resultsVisible(status: PollPublicStatus, hasVoted: boolean): boolean {
  return hasVoted || status === 'closed';
}

export interface PollResultOption {
  option_id: string;
  votes: number;
  /** null for a small sample (counts only). One decimal place. */
  percentage: number | null;
}

export interface PollResults {
  total_votes: number;
  small_sample: boolean;
  options: PollResultOption[];
}

export function buildPollResults(
  counts: { option_id: string; votes: number }[],
  minVotesForPercentage: number = POLL_MIN_VOTES_FOR_PERCENTAGE,
): PollResults {
  const total = counts.reduce((sum, c) => sum + c.votes, 0);
  const small = total < minVotesForPercentage;
  return {
    total_votes: total,
    small_sample: small,
    options: counts.map((c) => ({
      option_id: c.option_id,
      votes: c.votes,
      percentage: small || total === 0 ? null : Math.round((c.votes / total) * 1000) / 10,
    })),
  };
}
