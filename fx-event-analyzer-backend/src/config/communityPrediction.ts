/**
 * 予想の設定値(K3: 締切 15 分・時間枠 15/30/60。コミュニティ Phase 1)。
 * 値を変えるときはこの 1 か所だけを直す。時間枠は DB の
 * post_predictions.window_minutes の CHECK (15, 30, 60) と一致させる。
 */

/** 予想の締切: 発表のこの分数前まで。 */
export const PREDICTION_DEADLINE_MINUTES = 15;

/** 予想の評価の時間枠(分)。 */
export const PREDICTION_WINDOW_MINUTES: readonly number[] = [15, 30, 60];
