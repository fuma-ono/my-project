/**
 * /api/v1 の全体レート制限の設定。API_RATE_LIMIT_PER_MINUTE(1 ユーザー・1 分あたりの上限)。
 * 未設定・不正値は既定 120。'0' は制限なし(緊急時に Render の環境変数で外す用)。
 */
export const DEFAULT_API_RATE_LIMIT_PER_MINUTE = 120;
export const API_RATE_LIMIT_WINDOW_MS = 60_000;

export function parseApiRateLimitPerMinute(value: string | undefined): number {
  if (value === undefined || value.trim() === '') return DEFAULT_API_RATE_LIMIT_PER_MINUTE;
  const n = Number(value.trim());
  if (!Number.isInteger(n) || n < 0 || n > 100_000) return DEFAULT_API_RATE_LIMIT_PER_MINUTE;
  return n;
}
