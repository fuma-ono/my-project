import type { CommunityAccessMode, CommunityWriteOperation } from '../domain/communityAccess.js';

/**
 * 許可リスト(方式 c)の設定(B10b。K1-1 = a + c、K1-1b = 書き込みだけを制御、オーナー確定 2026-12-02)。
 *
 * 制御する操作は投稿の作成・編集とコメントの作成の 3 つだけ。閲覧・投票・いいね・保存・通報・ブロック・退会・
 * 管理は制御しない(型にも無い)。集合は固定で、環境変数では変えない。
 */
export const COMMUNITY_ALLOWLIST_CONTROLLED_OPERATIONS: ReadonlySet<CommunityWriteOperation> =
  new Set<CommunityWriteOperation>(['post.create', 'post.edit', 'comment.create']);

/** 許可リストの有効化フラグ(環境変数)。'true' のときだけ有効。未設定・空・それ以外はすべて無効(既定 OFF)。 */
export const COMMUNITY_BETA_ALLOWLIST_ENV_VAR = 'COMMUNITY_BETA_ALLOWLIST_ENABLED';

export function parseCommunityBetaAllowlistEnabled(value: string | undefined): boolean {
  return value === 'true';
}

/**
 * フラグ → mode。OFF = 'open'(許可リストを読まず、誰でも書き込める = 出荷時の既定)、ON = 'invite_only'。
 * 設定の読み違いは OFF 側に倒れる(フラグは明示的な 'true' だけを受け付ける)。
 */
export function communityAllowlistMode(enabled: boolean): CommunityAccessMode {
  return enabled ? 'invite_only' : 'open';
}
