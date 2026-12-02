import type { SupabaseClient } from '@supabase/supabase-js';
import type { WriteMode } from '../domain/communityWriteMode.js';

/**
 * community_settings (key / value). Read and written by the Backend (service_role) only; the table is closed to
 * anon / authenticated (B1). The kill switch is the 'write_mode' row.
 */

export const WRITE_MODE_KEY = 'write_mode';

/** The raw stored value of write_mode; null when the row does not exist. Throws on a DB error (the caller fails closed). */
export async function readWriteModeSetting(supabase: SupabaseClient): Promise<string | null> {
  const { data, error } = await supabase
    .from('community_settings')
    .select('value')
    .eq('key', WRITE_MODE_KEY)
    .maybeSingle<{ value: string }>();
  if (error) throw error;
  return data === null ? null : data.value;
}

/**
 * Changes write_mode and records the change in moderation_actions in ONE transaction (community_set_write_mode).
 * `actor` is who did it ('owner'). Returns the previous raw value (null when there was no row).
 */
export async function changeWriteMode(
  supabase: SupabaseClient,
  mode: WriteMode,
  actor: string,
  requestId?: string,
): Promise<string | null> {
  const { data, error } = await supabase.rpc('community_set_write_mode', {
    p_mode: mode,
    p_actor: actor,
    p_request_id: requestId ?? null,
  });
  if (error) throw error;
  return (data as string | null) ?? null;
}
