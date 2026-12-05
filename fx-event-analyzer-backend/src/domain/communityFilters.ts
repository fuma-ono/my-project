import { PREDICTION_DEADLINE_MINUTES } from '../config/communityPrediction.js';

/**
 * 発表の日付だけ(時刻は返さない)。日付案2: EXACT はアプリのタイムゾーン(初期値: 東京)の暦日、
 * それ以外(DATE_ONLY / APPROXIMATE / UNKNOWN)は保存値の UTC の暦日(換算しない)。
 */
export function eventDateOnly(releaseDatetime: string, precision: string, timeZone: string): string {
  const instant = new Date(releaseDatetime);
  if (precision !== 'EXACT') return instant.toISOString().slice(0, 10);
  // en-CA は YYYY-MM-DD で整形される。
  return new Intl.DateTimeFormat('en-CA', {
    timeZone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(instant);
}

/** 締切の時刻 = 発表の X 分前。 */
export function predictionDeadline(releaseDatetime: string, deadlineMinutes = PREDICTION_DEADLINE_MINUTES): Date {
  return new Date(Date.parse(releaseDatetime) - deadlineMinutes * 60_000);
}

export interface PredictableCandidate {
  release_datetime: string;
  release_datetime_precision: string;
  status: string;
}

/**
 * 予想できるイベント: EXACT・SCHEDULED・締切より前(now < 発表 - X 分。ちょうど締切の時刻は不可)。
 * 判定はサーバーの時計(クライアントの時計は信用しない)。
 */
export function isPredictable(
  event: PredictableCandidate,
  now: Date,
  deadlineMinutes = PREDICTION_DEADLINE_MINUTES,
): boolean {
  return (
    event.release_datetime_precision === 'EXACT' &&
    event.status === 'SCHEDULED' &&
    now.getTime() < predictionDeadline(event.release_datetime, deadlineMinutes).getTime()
  );
}
