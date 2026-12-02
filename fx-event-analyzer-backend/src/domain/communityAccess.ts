/**
 * 招待制ベータ(許可リスト)のアクセス判定。純粋関数(DB・環境を読まない)。B10a = 骨組みだけ。
 *
 * - どの操作を制御するか(controlledOperations)と mode は呼び出し側が渡す。ここには既定を持たない
 *   (決めるのは B10b。config/communityAccess.ts の集合は B10a の出荷時は空)。
 * - 制御の対象は書き込み(post.create / post.edit / comment.create)だけ。閲覧・投票・いいね・保存・通報・ブロック・
 *   退会は、この型に含まれないので制御できない。
 * - 利用者はユーザー ID(community_beta_members.user_id)で識別する。メールでは判定しない。
 */
export type CommunityWriteOperation = 'post.create' | 'post.edit' | 'comment.create';

/** 許可リストの mode。null = 未決(制限しない)。 */
export type CommunityAccessMode = 'invite_only' | 'open';

export type CommunityAccessReason = 'NOT_INVITED';

export interface CommunityAccessInput {
  /** null = 未決。invite_only のときだけ許可リストで制限する。 */
  mode: CommunityAccessMode | null;
  /** 許可リストで制御する操作の集合。空 = 何も制御しない。 */
  controlledOperations: ReadonlySet<CommunityWriteOperation>;
  /** community_beta_members に user_id の行があるか。 */
  isMember: boolean;
}

export interface CommunityAccessDecision {
  can_post: boolean;
  can_comment: boolean;
  /** 許可されない操作が 1 つでもあるときだけ 'NOT_INVITED'。それ以外は null。 */
  reason: CommunityAccessReason | null;
}

/** 許可リストの判定に利用者の所属(DB の読み取り)が必要か。不要なら DB を読まない。 */
export function requiresMembershipLookup(
  mode: CommunityAccessMode | null,
  controlledOperations: ReadonlySet<CommunityWriteOperation>,
): boolean {
  return mode === 'invite_only' && controlledOperations.size > 0;
}

/** 1 つの書き込み操作が許可されるか。制御対象でない操作・mode が invite_only でないときは常に true。 */
export function canPerformWrite(operation: CommunityWriteOperation, input: CommunityAccessInput): boolean {
  if (!requiresMembershipLookup(input.mode, input.controlledOperations)) {
    return true;
  }
  if (!input.controlledOperations.has(operation)) {
    return true;
  }
  return input.isMember;
}

/** GET /community/me/access 用。can_post = post.create、can_comment = comment.create。 */
export function evaluateCommunityAccess(input: CommunityAccessInput): CommunityAccessDecision {
  const can_post = canPerformWrite('post.create', input);
  const can_comment = canPerformWrite('comment.create', input);
  return { can_post, can_comment, reason: can_post && can_comment ? null : 'NOT_INVITED' };
}
