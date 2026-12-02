import type { CommunityAccessMode, CommunityWriteOperation } from '../domain/communityAccess.js';

/**
 * 許可リストの設定(B10a = 骨組み)。
 * 制御する操作の集合は空、mode は未決(null)のまま出荷する。B10b が、K1-1・K1-1b の確定に従って
 * 集合(投稿・コメントだけ)と mode の既定を設定し、書き込みのガードのフック(B2)に配線する。
 */
export const COMMUNITY_ALLOWLIST_CONTROLLED_OPERATIONS: ReadonlySet<CommunityWriteOperation> = new Set();

export const COMMUNITY_ALLOWLIST_MODE: CommunityAccessMode | null = null;
