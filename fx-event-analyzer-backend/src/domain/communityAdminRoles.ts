import { createHmac, randomBytes, timingSafeEqual } from 'node:crypto';

/**
 * Roles and permissions of the community /admin (B11; admin_design.txt chapters 2 and 3.2b). Pure functions only.
 *
 *   OWNER     the owner secret (ADMIN_API_KEY_OWNER). May do everything the API offers.
 *   DELEGATE  one low-privilege token (X-Community-Admin-Token) with scopes. May read reports, hide / restore, restrict
 *             a user for at most 7 days, send fixed notices, pause the kill switch. NEVER: ban, remove, resume writes,
 *             create / revoke tokens, change settings, delete anything (there is no delete route at all).
 */

export const DELEGATE_SCOPES = [
  'reports:read',
  'posts:hide',
  'posts:restore',
  'users:restrict',
  'allowlist:edit',
  'notices:send',
  'kill-switch:pause',
] as const;
export type DelegateScope = (typeof DELEGATE_SCOPES)[number];

/** Scopes only the owner has; they can never be put on a delegate token (the DB CHECK refuses them too). */
export const OWNER_ONLY_SCOPES = [
  'kill-switch:resume',
  'users:ban',
  'posts:remove',
  'tokens:manage',
  'settings:edit',
] as const;
export type OwnerOnlyScope = (typeof OWNER_ONLY_SCOPES)[number];

export type AdminScope = DelegateScope | OwnerOnlyScope;

export type AdminActor =
  | { kind: 'OWNER'; ref: 'owner'; actor: 'owner' }
  | { kind: 'DELEGATE'; ref: string; actor: string; scopes: readonly string[] };

export function delegateActor(tokenId: string, scopes: readonly string[]): AdminActor {
  return { kind: 'DELEGATE', ref: tokenId, actor: `delegate:${tokenId}`, scopes };
}

export const OWNER_ACTOR: AdminActor = { kind: 'OWNER', ref: 'owner', actor: 'owner' };

/** The owner has every scope; a delegate has exactly the delegate scopes on its token. */
export function hasScope(actor: AdminActor, scope: AdminScope): boolean {
  if (actor.kind === 'OWNER') return true;
  return (DELEGATE_SCOPES as readonly string[]).includes(scope) && actor.scopes.includes(scope);
}

// ---- which scope an action needs -------------------------------------------------------------------------------

export type AdminActionName =
  'hide' | 'remove' | 'restore' | 'approve' | 'dismiss_report' | 'warn' | 'mute' | 'suspend' | 'ban';

/**
 * The scope an operator action needs. Approving a held item and dismissing a report are "leave it visible" decisions
 * like restore, so they use posts:restore. A warning is a fixed notice (notices:send). Restoring a USER is lifting a
 * restriction (users:restrict). remove (status 'removed') and ban are the owner's.
 */
export function scopeForAction(
  action: AdminActionName,
  targetType: 'post' | 'comment' | 'user' | undefined,
): AdminScope {
  switch (action) {
    case 'hide':
      return 'posts:hide';
    case 'remove':
      return 'posts:remove';
    case 'approve':
    case 'dismiss_report':
      return 'posts:restore';
    case 'restore':
      return targetType === 'user' ? 'users:restrict' : 'posts:restore';
    case 'warn':
      return 'notices:send';
    case 'mute':
    case 'suspend':
      return 'users:restrict';
    case 'ban':
      return 'users:ban';
  }
}

/** Actions that need a reason code (who / when / what / WHY in the audit log). Restoring and approving do not. */
export const REASON_REQUIRED_ACTIONS: readonly AdminActionName[] = ['hide', 'remove', 'warn', 'mute', 'suspend', 'ban'];

/** A delegate's restriction lasts 1 to 7 days (admin_design.txt chapter 2). */
export const DELEGATE_MAX_RESTRICT_DAYS = 7;
export const MAX_RESTRICT_DAYS = 365;

// ---- delegate token --------------------------------------------------------------------------------------------

export const DELEGATE_TOKEN_PREFIX = 'cadm_';
/** 32 random bytes in base64url = 43 characters. */
const TOKEN_FORMAT = /^cadm_[A-Za-z0-9_-]{43}$/;
export const ADMIN_TOKEN_PEPPER_MIN_LENGTH = 32;
export const DEFAULT_TOKEN_TTL_DAYS = 30;
export const MAX_TOKEN_TTL_DAYS = 90;

/** A new opaque token: "cadm_" + 32 random bytes (base64url). Shown to the owner once; only its hash is stored. */
export function generateDelegateToken(): string {
  return `${DELEGATE_TOKEN_PREFIX}${randomBytes(32).toString('base64url')}`;
}

export function looksLikeDelegateToken(value: unknown): value is string {
  return typeof value === 'string' && TOKEN_FORMAT.test(value);
}

/** HMAC-SHA256 (hex) of the token with the server pepper. The pepper never leaves the server environment. */
export function hashDelegateToken(token: string, pepper: string): string {
  return createHmac('sha256', pepper).update(token, 'utf8').digest('hex');
}

export function pepperUsable(pepper: string | undefined): pepper is string {
  return typeof pepper === 'string' && pepper.length >= ADMIN_TOKEN_PEPPER_MIN_LENGTH;
}

/** Constant-time comparison of two hex digests. */
export function hashesEqual(a: string, b: string): boolean {
  const left = Buffer.from(a, 'utf8');
  const right = Buffer.from(b, 'utf8');
  if (left.length !== right.length) return false;
  return timingSafeEqual(left, right);
}

/** A stored token row is usable when it is not revoked and not expired. */
export function tokenIsActive(row: { revoked_at: string | null; expires_at: string }, now: Date): boolean {
  return row.revoked_at === null && Date.parse(row.expires_at) > now.getTime();
}

// ---- rate limits (admin_design.txt 3.2) -------------------------------------------------------------------------

export const RATE_LIMITS = {
  delegatePerMinute: { limit: 60, windowMs: 60_000 },
  /** "close to destructive" operations: restricting a user (and allow-list removal): 10 per hour. */
  delegateRestrictPerHour: { limit: 10, windowMs: 3_600_000 },
  ownerPerMinute: { limit: 120, windowMs: 60_000 },
} as const;

export interface RateLimiter {
  /** Records one hit for `key`; false = over the limit (the hit is NOT counted then). */
  hit(key: string, limit: number, windowMs: number): boolean;
}

/** Sliding-window limiter in process memory (one Render instance in the beta). `now` is injectable for tests. */
export function createRateLimiter(now: () => number = Date.now): RateLimiter {
  const hits = new Map<string, number[]>();
  return {
    hit(key, limit, windowMs) {
      const t = now();
      const recent = (hits.get(key) ?? []).filter((time) => t - time < windowMs);
      if (recent.length >= limit) {
        hits.set(key, recent);
        return false;
      }
      recent.push(t);
      hits.set(key, recent);
      return true;
    },
  };
}
