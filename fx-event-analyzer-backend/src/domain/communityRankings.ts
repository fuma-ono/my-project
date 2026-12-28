/**
 * Community rankings and author strengths: pure functions only (no DB, no clock except what is passed in).
 * Design: owner spec item 4 (popularity = likes + followers, streak, strong pairs/events, accuracy).
 *
 * - Popularity score = likes received on published posts + followers. Followers come from the follow feature (a separate
 *   branch); until it lands the follower count is 0 for everyone and the response says follower_data = PREPARING.
 * - Streak = consecutive calendar weeks (Japan time, Monday start) with at least one published post. The current week
 *   not yet having a post does not break a streak that was alive last week.
 * - Accuracy = HIT / (HIT + MISS). DRAW (no change) is not counted. An author appears only with at least
 *   ACCURACY_MIN_GRADED graded predictions (a hit rate from one or two predictions would be noise).
 */

export const RANKING_PAGE_DEFAULT = 20;
export const RANKING_PAGE_MAX = 50;
/** Candidates read from SQL before the follower merge / sort (the SQL function caps at 500). */
export const POPULARITY_CANDIDATE_LIMIT = 300;
/** How many weeks of post history feed the streak ranking. */
export const STREAK_LOOKBACK_WEEKS = 52;
export const ACCURACY_MIN_GRADED = 5;
export const STRENGTH_TOP_N = 3;

export interface RankedAuthor {
  id: string;
  handle: string | null;
  display_name: string;
}

const DAY_MS = 86_400_000;
const JST_OFFSET_MS = 9 * 3_600_000;

/** Monday (YYYY-MM-DD) of the Japan-time week that contains `now`. Matches date_trunc('week', ts at time zone 'Asia/Tokyo'). */
export function weekStartJst(now: Date): string {
  const jst = new Date(now.getTime() + JST_OFFSET_MS);
  const dayOfWeek = (jst.getUTCDay() + 6) % 7; // Monday = 0
  const monday = new Date(Date.UTC(jst.getUTCFullYear(), jst.getUTCMonth(), jst.getUTCDate() - dayOfWeek));
  return monday.toISOString().slice(0, 10);
}

/** Start of the lookback period (UTC instant) = `weeks` weeks before the current Japan-time Monday. */
export function lookbackStart(now: Date, weeks: number): Date {
  const monday = Date.parse(`${weekStartJst(now)}T00:00:00Z`) - JST_OFFSET_MS;
  return new Date(monday - weeks * 7 * DAY_MS);
}

export interface StreakResult {
  current_streak: number;
  longest_streak: number;
  active_weeks: number;
}

/** `weeks` are Monday dates (YYYY-MM-DD), any order, duplicates allowed. */
export function computeStreak(weeks: readonly string[], currentWeek: string): StreakResult {
  const sorted = [...new Set(weeks)].sort();
  if (sorted.length === 0) return { current_streak: 0, longest_streak: 0, active_weeks: 0 };
  const dayIndex = (w: string) => Math.round(Date.parse(`${w}T00:00:00Z`) / (7 * DAY_MS));
  let longest = 1;
  let run = 1;
  for (let i = 1; i < sorted.length; i++) {
    run = dayIndex(sorted[i]!) - dayIndex(sorted[i - 1]!) === 1 ? run + 1 : 1;
    if (run > longest) longest = run;
  }
  // The streak that ends at the last active week counts as current only if that week is this week or last week.
  const last = sorted[sorted.length - 1]!;
  const gap = dayIndex(currentWeek) - dayIndex(last);
  let current = 0;
  if (gap === 0 || gap === 1) {
    current = 1;
    for (let i = sorted.length - 1; i > 0; i--) {
      if (dayIndex(sorted[i]!) - dayIndex(sorted[i - 1]!) === 1) current++;
      else break;
    }
  }
  return { current_streak: current, longest_streak: longest, active_weeks: sorted.length };
}

/** Competition ranking: equal keys share a rank (1, 2, 2, 4). `keyOf` is compared by string equality. */
export function assignRanks<T>(sorted: readonly T[], keyOf: (item: T) => string): (T & { rank: number })[] {
  const out: (T & { rank: number })[] = [];
  sorted.forEach((item, index) => {
    const previous = out[index - 1];
    const rank = previous !== undefined && keyOf(previous) === keyOf(item) ? previous.rank : index + 1;
    out.push({ ...item, rank });
  });
  return out;
}

const byNameThenId = (a: { id: string; display_name: string }, b: { id: string; display_name: string }) =>
  a.id < b.id ? -1 : a.id > b.id ? 1 : 0;

// ---------------------------------------------------------------------------
// Popularity
// ---------------------------------------------------------------------------
export interface PopularityCandidate extends RankedAuthor {
  post_count: number;
  like_total: number;
}

export interface PopularityEntry extends RankedAuthor {
  rank: number;
  like_total: number;
  follower_count: number;
  post_count: number;
  score: number;
}

export function buildPopularityRanking(
  candidates: readonly PopularityCandidate[],
  followerCounts: ReadonlyMap<string, number>,
  limit: number,
): PopularityEntry[] {
  const rows = candidates.map((c) => {
    const followers = followerCounts.get(c.id) ?? 0;
    return { ...c, follower_count: followers, score: c.like_total + followers };
  });
  rows.sort((a, b) => b.score - a.score || b.like_total - a.like_total || byNameThenId(a, b));
  return assignRanks(rows.slice(0, limit), (r) => String(r.score));
}

// ---------------------------------------------------------------------------
// Streak
// ---------------------------------------------------------------------------
export interface ActiveWeekRow extends RankedAuthor {
  week_start: string;
}

export interface StreakEntry extends RankedAuthor, StreakResult {
  rank: number;
}

export function buildStreakRanking(rows: readonly ActiveWeekRow[], currentWeek: string, limit: number): StreakEntry[] {
  const byAuthor = new Map<string, { author: RankedAuthor; weeks: string[] }>();
  for (const row of rows) {
    const entry = byAuthor.get(row.id) ?? {
      author: { id: row.id, handle: row.handle, display_name: row.display_name },
      weeks: [],
    };
    entry.weeks.push(row.week_start);
    byAuthor.set(row.id, entry);
  }
  const scored = [...byAuthor.values()]
    .map(({ author, weeks }) => ({ ...author, ...computeStreak(weeks, currentWeek) }))
    .filter((e) => e.current_streak > 0);
  scored.sort(
    (a, b) =>
      b.current_streak - a.current_streak ||
      b.active_weeks - a.active_weeks ||
      b.longest_streak - a.longest_streak ||
      byNameThenId(a, b),
  );
  return assignRanks(scored.slice(0, limit), (e) => `${e.current_streak}:${e.active_weeks}`);
}

// ---------------------------------------------------------------------------
// Accuracy
// ---------------------------------------------------------------------------
export interface AccuracyCounts {
  hits: number;
  misses: number;
  draws: number;
}

export interface AccuracySummary extends AccuracyCounts {
  graded: number;
  /** hits / (hits + misses), percent with one decimal; null while fewer than ACCURACY_MIN_GRADED graded. */
  hit_rate: number | null;
}

export function summarizeAccuracy(counts: AccuracyCounts, minGraded: number = ACCURACY_MIN_GRADED): AccuracySummary {
  const graded = counts.hits + counts.misses;
  return {
    ...counts,
    graded,
    hit_rate: graded >= minGraded && graded > 0 ? Math.round((counts.hits / graded) * 1000) / 10 : null,
  };
}

export interface AccuracyCandidate extends RankedAuthor, AccuracyCounts {}
export interface AccuracyEntry extends RankedAuthor, AccuracySummary {
  rank: number;
}

export function buildAccuracyRanking(
  rows: readonly AccuracyCandidate[],
  limit: number,
  minGraded: number = ACCURACY_MIN_GRADED,
): AccuracyEntry[] {
  const scored = rows
    .map((r) => ({ id: r.id, handle: r.handle, display_name: r.display_name, ...summarizeAccuracy(r, minGraded) }))
    .filter((r) => r.hit_rate !== null);
  scored.sort((a, b) => b.hit_rate! - a.hit_rate! || b.graded - a.graded || byNameThenId(a, b));
  return assignRanks(scored.slice(0, limit), (e) => `${e.hit_rate}:${e.graded}`);
}

// ---------------------------------------------------------------------------
// Strengths (得意通貨ペア・得意イベント)
// ---------------------------------------------------------------------------
export interface StrengthItem {
  key: string;
  label: string;
  post_count: number;
}

/** Most frequent labels first (count desc, then label asc). `entries` = one {key, label} per post; null key = not set. */
export function topStrengths(
  entries: readonly { key: string | null; label: string | null }[],
  topN: number = STRENGTH_TOP_N,
): StrengthItem[] {
  const counts = new Map<string, StrengthItem>();
  for (const { key, label } of entries) {
    if (key === null || label === null) continue;
    const existing = counts.get(key);
    if (existing) existing.post_count++;
    else counts.set(key, { key, label, post_count: 1 });
  }
  return [...counts.values()]
    .sort((a, b) => b.post_count - a.post_count || (a.label < b.label ? -1 : a.label > b.label ? 1 : 0))
    .slice(0, topN);
}
