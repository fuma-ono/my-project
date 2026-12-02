/**
 * 書き込みの補助スイッチ COMMUNITY_WRITE_ENABLED(first_batch_task_cards.txt B5 のキルスイッチ仕様 / K-7)。
 * DB(community_settings.write_mode)が使えないときの最後の手段。false のとき、DB の値に関わらず paused_all として扱う。
 * 変更は Render の再起動が要る。
 *
 * 未設定・空・'true'・'1'・'on'・'yes' は有効(通常)。それ以外('false'・'0'・'off'・'no' と、綴りの誤りを含むすべて)は
 * 無効 = 停止。止めたい意図の打ち間違いで停止しないよりは、停止側に倒す(fail-closed)。
 */
export const COMMUNITY_WRITE_ENABLED_ENV_VAR = 'COMMUNITY_WRITE_ENABLED';

export function parseCommunityWriteEnabled(value: string | undefined): boolean {
  if (value === undefined) return true;
  const normalized = value.trim().toLowerCase();
  return normalized === '' || ['true', '1', 'on', 'yes'].includes(normalized);
}
