import { describe, expect, it } from 'vitest';
import {
  createRateLimiter,
  DELEGATE_SCOPES,
  delegateActor,
  generateDelegateToken,
  hasScope,
  hashDelegateToken,
  hashesEqual,
  looksLikeDelegateToken,
  OWNER_ACTOR,
  OWNER_ONLY_SCOPES,
  pepperUsable,
  scopeForAction,
  tokenIsActive,
} from '../../src/domain/communityAdminRoles.js';

describe('scopes', () => {
  it('the owner has every scope; a delegate only the scopes on its token and never an owner-only one', () => {
    for (const scope of [...DELEGATE_SCOPES, ...OWNER_ONLY_SCOPES]) expect(hasScope(OWNER_ACTOR, scope)).toBe(true);
    const delegate = delegateActor('t1', [...DELEGATE_SCOPES]);
    for (const scope of DELEGATE_SCOPES) expect(hasScope(delegate, scope)).toBe(true);
    for (const scope of OWNER_ONLY_SCOPES) expect(hasScope(delegate, scope)).toBe(false);
    // even a (corrupt) token row that lists an owner-only scope does not grant it
    expect(hasScope(delegateActor('t1', [...OWNER_ONLY_SCOPES]), 'users:ban')).toBe(false);
    expect(hasScope(delegateActor('t1', ['posts:hide']), 'posts:restore')).toBe(false);
  });

  it('the spec lists exactly these delegate scopes (admin_design.txt 3.2b)', () => {
    expect([...DELEGATE_SCOPES].sort()).toEqual(
      [
        'allowlist:edit',
        'kill-switch:pause',
        'notices:send',
        'posts:hide',
        'posts:restore',
        'reports:read',
        'users:restrict',
      ].sort(),
    );
    expect([...OWNER_ONLY_SCOPES]).toEqual(
      expect.arrayContaining(['kill-switch:resume', 'users:ban', 'tokens:manage', 'settings:edit']),
    );
  });

  it('the scope an action needs', () => {
    expect(scopeForAction('hide', 'post')).toBe('posts:hide');
    expect(scopeForAction('restore', 'comment')).toBe('posts:restore');
    expect(scopeForAction('restore', 'user')).toBe('users:restrict');
    expect(scopeForAction('approve', 'post')).toBe('posts:restore');
    expect(scopeForAction('dismiss_report', undefined)).toBe('posts:restore');
    expect(scopeForAction('mute', 'user')).toBe('users:restrict');
    expect(scopeForAction('suspend', 'user')).toBe('users:restrict');
    expect(scopeForAction('warn', 'user')).toBe('notices:send');
    expect(scopeForAction('ban', 'user')).toBe('users:ban');
    expect(scopeForAction('remove', 'post')).toBe('posts:remove');
  });
});

describe('delegate token', () => {
  it('is "cadm_" + 32 random bytes in base64url, different every time', () => {
    const a = generateDelegateToken();
    const b = generateDelegateToken();
    expect(a).toMatch(/^cadm_[A-Za-z0-9_-]{43}$/);
    expect(a).not.toBe(b);
    expect(looksLikeDelegateToken(a)).toBe(true);
    for (const bad of ['', 'cadm_', 'cadm_short', `${a}x`, a.slice(1), undefined, 42])
      expect(looksLikeDelegateToken(bad)).toBe(false);
  });

  it('the hash is a 64-hex HMAC-SHA256 that depends on the pepper and does not contain the token', () => {
    const token = generateDelegateToken();
    const hash = hashDelegateToken(token, 'p'.repeat(32));
    expect(hash).toMatch(/^[0-9a-f]{64}$/);
    expect(hash).toBe(hashDelegateToken(token, 'p'.repeat(32)));
    expect(hash).not.toBe(hashDelegateToken(token, 'q'.repeat(32)));
    expect(hash).not.toBe(hashDelegateToken(generateDelegateToken(), 'p'.repeat(32)));
  });

  it('hashesEqual compares exactly (different length is false, no throw)', () => {
    expect(hashesEqual('ab', 'ab')).toBe(true);
    expect(hashesEqual('ab', 'ac')).toBe(false);
    expect(hashesEqual('ab', 'abc')).toBe(false);
  });

  it('the pepper must be at least 32 characters', () => {
    expect(pepperUsable(undefined)).toBe(false);
    expect(pepperUsable('x'.repeat(31))).toBe(false);
    expect(pepperUsable('x'.repeat(32))).toBe(true);
  });

  it('active = not revoked and not expired (expiry exactly now is expired)', () => {
    const now = new Date('2026-12-03T00:00:00Z');
    expect(tokenIsActive({ revoked_at: null, expires_at: '2026-12-03T00:00:01Z' }, now)).toBe(true);
    expect(tokenIsActive({ revoked_at: null, expires_at: '2026-12-03T00:00:00Z' }, now)).toBe(false);
    expect(tokenIsActive({ revoked_at: null, expires_at: '2026-12-02T00:00:00Z' }, now)).toBe(false);
    expect(tokenIsActive({ revoked_at: '2026-12-02T00:00:00Z', expires_at: '2027-01-01T00:00:00Z' }, now)).toBe(false);
  });
});

describe('rate limiter', () => {
  it('allows `limit` hits per window, refuses the next without counting it, and recovers when the window slides', () => {
    let t = 1_000;
    const limiter = createRateLimiter(() => t);
    for (let i = 0; i < 3; i += 1) expect(limiter.hit('k', 3, 1000)).toBe(true);
    expect(limiter.hit('k', 3, 1000)).toBe(false);
    expect(limiter.hit('other', 3, 1000)).toBe(true);
    t += 999;
    expect(limiter.hit('k', 3, 1000)).toBe(false);
    t += 1;
    expect(limiter.hit('k', 3, 1000)).toBe(true);
  });
});
