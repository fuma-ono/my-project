import type { SupabaseClient } from '@supabase/supabase-js';
import { ApiError } from '../errors/ApiError.js';

/**
 * Delegate tokens, the audit log and the read-access log (service_role only). The token itself is never stored or
 * returned here: only its HMAC hash, which is never returned by any list.
 */

const NOT_FOUND = 'P0404';
const CONFLICT = 'P0409';

interface SqlError {
  code?: string;
  hint?: string | null;
}

function mapTokenError(error: SqlError): never {
  if (error.code === NOT_FOUND) throw ApiError.notFound();
  if (error.code === CONFLICT) {
    throw new ApiError('CONFLICT', 'This token operation is not possible in the current state.', {
      reason: error.hint ?? 'CONFLICT',
    });
  }
  throw error as Error;
}

export interface StoredAdminToken {
  id: string;
  token_hash: string;
  scopes: string[];
  expires_at: string;
  revoked_at: string | null;
}

/** The token row for a hash (null = unknown). Throws on a DB error: the caller fails closed (never "allowed"). */
export async function findAdminTokenByHash(supabase: SupabaseClient, hash: string): Promise<StoredAdminToken | null> {
  const { data, error } = await supabase
    .from('community_admin_tokens')
    .select('id, token_hash, scopes, expires_at, revoked_at')
    .eq('token_hash', hash)
    .maybeSingle<StoredAdminToken>();
  if (error) throw error;
  return data;
}

export async function touchAdminToken(supabase: SupabaseClient, id: string): Promise<void> {
  const { error } = await supabase
    .from('community_admin_tokens')
    .update({ last_used_at: new Date().toISOString() })
    .eq('id', id);
  if (error) throw error;
}

export interface NewAdminToken {
  label: string;
  tokenHash: string;
  scopes: readonly string[];
  expiresAt: Date;
  createdBy: string;
  requestId?: string | undefined;
}

/** Creates the token and its audit row in one transaction. 409 ACTIVE_TOKEN_EXISTS while another token is active. */
export async function createAdminToken(
  supabase: SupabaseClient,
  token: NewAdminToken,
): Promise<{ id: string; expires_at: string }> {
  const { data, error } = await supabase.rpc('community_create_admin_token', {
    p_label: token.label,
    p_token_hash: token.tokenHash,
    p_scopes: [...token.scopes],
    p_expires_at: token.expiresAt.toISOString(),
    p_created_by: token.createdBy,
    p_request_id: token.requestId ?? null,
  });
  if (error) mapTokenError(error);
  const row = (Array.isArray(data) ? data[0] : data) as { id: string; expires_at: string } | undefined;
  if (row === undefined) throw ApiError.internal();
  return row;
}

/** Sets revoked_at (never a DELETE) and writes the audit row. Effective at once: the next request with it is 401. */
export async function revokeAdminToken(
  supabase: SupabaseClient,
  id: string,
  actor: string,
  requestId?: string,
): Promise<void> {
  const { error } = await supabase.rpc('community_revoke_admin_token', {
    p_id: id,
    p_actor: actor,
    p_request_id: requestId ?? null,
  });
  if (error) mapTokenError(error);
}

export interface AdminTokenListItem {
  id: string;
  role: string;
  label: string;
  scopes: string[];
  created_by: string;
  created_at: string;
  expires_at: string;
  revoked_at: string | null;
  last_used_at: string | null;
}

/** The owner's list. token_hash is not selected, so it cannot appear in a response. */
export async function listAdminTokens(supabase: SupabaseClient, limit: number): Promise<AdminTokenListItem[]> {
  const { data, error } = await supabase
    .from('community_admin_tokens')
    .select('id, role, label, scopes, created_by, created_at, expires_at, revoked_at, last_used_at')
    .order('created_at', { ascending: false })
    .limit(limit);
  if (error) throw error;
  return data ?? [];
}

export interface AccessLogEntry {
  tokenId: string;
  route: string;
  targetType?: 'post' | 'comment' | 'user' | 'report' | undefined;
  targetId?: string | undefined;
  requestId?: string | undefined;
}

/** A delegate read personal data (a report list / held items): one append-only row. No IP is stored. */
export async function recordAdminAccess(supabase: SupabaseClient, entry: AccessLogEntry): Promise<void> {
  const { error } = await supabase.from('admin_access_log').insert({
    token_id: entry.tokenId,
    route: entry.route,
    target_type: entry.targetType ?? null,
    target_id: entry.targetId ?? null,
    request_id: entry.requestId ?? null,
  });
  if (error) throw error;
}

export interface AuditLogItem {
  id: string;
  action: string;
  target_type: string;
  target_id: string | null;
  report_id: string | null;
  reason: string | null;
  actor_kind: string;
  actor_ref: string;
  before_status: string | null;
  after_status: string | null;
  request_id: string | null;
  created_at: string;
}

/** The audit log, newest first. `actorRef` restricts it to one actor (a delegate sees only its own). */
export async function listAuditLog(
  supabase: SupabaseClient,
  options: { actorRef?: string | undefined; limit: number; offset: number },
): Promise<AuditLogItem[]> {
  let query = supabase
    .from('moderation_actions')
    .select(
      'id, action, target_type, target_id, report_id, reason, actor_kind, actor_ref, before_status, after_status, request_id, created_at',
    )
    .order('created_at', { ascending: false })
    .range(options.offset, options.offset + options.limit - 1);
  if (options.actorRef !== undefined) query = query.eq('actor_ref', options.actorRef);
  const { data, error } = await query;
  if (error) throw error;
  return data ?? [];
}
