import { z } from 'zod';
import { parsePriceFeaturesEnabled } from './priceFeatures.js';
import { parseTechnicalAnalysisEnabled } from './technicalAnalysis.js';
import { parsePriceBandRealEnabled } from './priceBandReal.js';
import { parseSpeechTextExposed } from './speechText.js';
import {
  parseCommunityDefaultOnFlag,
  parseCommunityPollsEnabled,
  parseCommunityWithdrawalEntryEnabled,
} from './communityFeatures.js';
import { parseCommunityPredictionsEnabled, parsePredictionDeadlineMinutes } from './communityPredictions.js';
import { parseCommunityBetaAllowlistEnabled } from './communityAccess.js';
import { parseCommunityWriteEnabled } from './communityWrite.js';
import { parseApiRateLimitPerMinute } from './apiRateLimit.js';
import {
  parseCommunityComparisonEnabled,
  parseCommunityGradingEnabled,
  parseCommunityRankingsEnabled,
} from './communityRankings.js';

/** An optional variable, where an empty value (`NAME=` in .env) also counts as unset. */
function optionalString(schema: z.ZodString) {
  return z.preprocess((value) => (value === '' ? undefined : value), schema.optional());
}

/**
 * Required server configuration. Unlike the iOS client (which must run
 * safely with no Supabase project configured — Phase 1), the Backend
 * server has no meaningful degraded mode: without a real Supabase project
 * it cannot serve anything, so it fails fast and loudly at startup instead
 * of limping along with undefined behavior.
 */
const envSchema = z.object({
  PORT: z.coerce.number().int().positive().default(3000),
  HOST: z.string().min(1).default('0.0.0.0'),
  LOG_LEVEL: z.enum(['fatal', 'error', 'warn', 'info', 'debug', 'trace', 'silent']).default('info'),
  SUPABASE_URL: z.string().url(),
  SUPABASE_SERVICE_ROLE_KEY: z.string().min(1),
  // StoreKit 2 transactions are only accepted for this bundle id
  // (POST /subscription/verify, api-design.md §25.1).
  APP_STORE_BUNDLE_ID: z.string().min(1).default('com.fumaono.fxeventanalyzer'),
  // SCR-020 不具合報告 → GitHub Issue (api-design.md §24.7). Optional: when
  // either is unset, bug reports are still stored and auto-replied, just
  // without an Issue. Server-only — never shipped in the iOS app.
  GITHUB_ISSUES_TOKEN: optionalString(z.string().min(1)),
  // "owner/name"
  GITHUB_ISSUES_REPO: optionalString(z.string().regex(/^[\w.-]+\/[\w.-]+$/, 'must be "owner/name"')),
  // Public origin of this API (e.g. "https://api.example.com"), used to build
  // absolute URLs such as speaker photo URLs (api-design.md §14.7). Optional:
  // when unset, the request's own protocol://host is used.
  PUBLIC_BASE_URL: optionalString(z.string().url()),
  // GET /api/v1/quality-report (HQ判断 2026-10-17: 実機テスト中に品質レポートを
  // 見られるようにする)。未設定ならルートは404(既定で無効)。設定したら
  // ?token=<この値> を付けてスマホのブラウザで開く。社内限定・READ-ONLY。
  INTERNAL_REPORT_TOKEN: optionalString(z.string().min(1)),
  // Sign in with Apple トークン失効(アカウント削除時、App Store Review 5.1.1(v))。4 つとも任意で、
  // 1 つでも未設定なら失効はスキップされ、削除は従来どおり行われる。Render の Environment にのみ設定する
  // (リポジトリ・ログ・チャットに出さない)。APPLE_PRIVATE_KEY は .p8 の中身(改行は \n 表記でも可)。
  APPLE_TEAM_ID: optionalString(z.string().min(1)),
  APPLE_KEY_ID: optionalString(z.string().min(1)),
  APPLE_PRIVATE_KEY: optionalString(z.string().min(1)),
  APPLE_CLIENT_ID: optionalString(z.string().min(1)),
  // 価格由来の機能(価格反応・チャート・pips・major_fx・レートアラート)。'true' のときだけ有効、既定 false
  // (オーナー決定 2026-11-24。config/priceFeatures.ts)。テストは Env のこの値を差し替える。
  PRICE_FEATURES_ENABLED: z.string().optional().transform(parsePriceFeaturesEnabled),
  // テクニカル分析 API(GET /fx-pairs/{id}/technical)。'true' のときだけ有効、既定 false。PRICE_FEATURES_ENABLED も true が前提で、
  // さらにデータ源の権利の台帳が確認済みでないと閉じたまま(config/technicalAnalysis.ts)。
  TECHNICAL_ANALYSIS_ENABLED: z.string().optional().transform(parseTechnicalAnalysisEnabled),
  // 価格帯分析の実データ経路(GET /price-bands)。'true' のときだけ有効、既定 false。PRICE_FEATURES_ENABLED も true が前提で、
  // さらにデータ源の権利の台帳が確認済みでないと閉じたまま(config/priceBandReal.ts)。
  PRICE_BAND_REAL_ENABLED: z.string().optional().transform(parsePriceBandRealEnabled),
  // 購入導線を出すか(iOS が見て、購入導線と「PRO で…」の文言を隠す)。'true' のときだけ有効、既定 false。バックエンドの挙動(locked / required_plan /
  // PLAN_LIMIT_EXCEEDED / POST /subscription/verify)は、この値で変えない(古いビルドとの互換)。GET /entitlements の purchases_enabled。
  // 要人発言の本文由来のテキスト(要約・原文抜粋・body_status など)を返すか。'true' のときだけ有効、既定 false
  // (オーナー決定 2026-11-25。config/speechText.ts)。
  SPEECH_TEXT_EXPOSED: z.string().optional().transform(parseSpeechTextExposed),
  PURCHASES_ENABLED: z.string().optional().transform(parsePriceFeaturesEnabled),
  // FREE の上限(過去の発表・過去イベント比較・通知の重要度・お気に入り)を適用するか。'true' のときだけ有効、既定 false
  // (オーナー決定 2026-11-25: 1.0 は無料のみ・購入なしなので上限を外す。1.1 で戻すときに true にする。domain/planLimits.ts)。
  FREE_LIMITS_ENFORCED: z.string().optional().transform(parsePriceFeaturesEnabled),
  // 『みんなの分析』の予想(B4)。COMMUNITY_PREDICTIONS_ENABLED が 'true' のときだけ予想つきの投稿を受け付ける(既定は無効 = 予想つきは 422。C-3 の判断が済むまで)。
  // COMMUNITY_PREDICTION_DEADLINE_MINUTES は締切 X(発表の X 分前、既定 15。config/communityPredictions.ts)。B9 の predictable-events も同じ値を使う。
  COMMUNITY_PREDICTIONS_ENABLED: z.string().optional().transform(parseCommunityPredictionsEnabled),
  COMMUNITY_PREDICTION_DEADLINE_MINUTES: z.string().optional().transform(parsePredictionDeadlineMinutes),
  // アプリへ返す機能フラグ(GET /community/me/access の features。config/communityFeatures.ts)。投票は既定 ON('false' のときだけ OFF)、退会の入口は既定 OFF('true' のときだけ ON)。
  COMMUNITY_POLLS_ENABLED: z.string().optional().transform(parseCommunityPollsEnabled),
  COMMUNITY_WITHDRAWAL_ENTRY_ENABLED: z.string().optional().transform(parseCommunityWithdrawalEntryEnabled),
  // ランキング・アプリとの分析比較(既定 ON、'false' で OFF)・予想の答え合わせと分析精度ランキング(既定 OFF、'true' で ON。COMMUNITY_PREDICTIONS_ENABLED も必要)。config/communityRankings.ts。
  COMMUNITY_RANKINGS_ENABLED: z.string().optional().transform(parseCommunityRankingsEnabled),
  COMMUNITY_COMPARISON_ENABLED: z.string().optional().transform(parseCommunityComparisonEnabled),
  COMMUNITY_GRADING_ENABLED: z.string().optional().transform(parseCommunityGradingEnabled),
  // フォロー・おすすめ(config/communityFeatures.ts)。どちらも既定 ON で、'false' のときだけ OFF。サーバー側でも強制する(フォロー 403 / 該当フィード 422)。
  COMMUNITY_FOLLOW_ENABLED: z.string().optional().transform(parseCommunityDefaultOnFlag),
  COMMUNITY_RECOMMENDED_ENABLED: z.string().optional().transform(parseCommunityDefaultOnFlag),
  // コメントのいいね(既定 ON、'false' で OFF)。OFF = いいね API は 403 COMMENT_LIKES_DISABLED・人気順は 422・コメントに like_count / liked_by_me を含めない。
  COMMUNITY_COMMENT_LIKES_ENABLED: z.string().optional().transform(parseCommunityDefaultOnFlag),
  // コミュニティの招待制ベータ(許可リスト = 方式 c。投稿・コメントの書き込みだけを許可リストの利用者に限る)。'true' のときだけ有効、既定 false(config/communityAccess.ts)。
  COMMUNITY_BETA_ALLOWLIST_ENABLED: z.string().optional().transform(parseCommunityBetaAllowlistEnabled),
  // 『みんなの分析』運営用の API(/admin/community/*)の秘密。未設定または 32 文字未満のときは admin は無効(常に 401)。
  // ローテーション中は ADMIN_API_KEY_OWNER_NEXT も受け付ける(admin_design.txt 3.2)。Render の Environment にのみ設定する。
  ADMIN_API_KEY_OWNER: optionalString(z.string().min(1)),
  ADMIN_API_KEY_OWNER_NEXT: optionalString(z.string().min(1)),
  // 代行者のトークン(B11)のハッシュに使うサーバーの秘密(HMAC-SHA256 の鍵)。32 文字以上。未設定・短いときは代行者のトークンは
  // 発行できず、受け付けない(オーナー用の秘密は影響なし)。変更すると発行済みのトークンはすべて無効になる。Render の Environment にのみ設定する。
  ADMIN_TOKEN_PEPPER: optionalString(z.string().min(1)),
  // 書き込みの補助スイッチ(first_batch_task_cards.txt B5 の K-7)。'false' など(下の関数)のとき、DB の値に関わらず paused_all。
  // 変更は Render の再起動が要る。未設定・'true' は通常どおり(DB の write_mode に従う)。
  COMMUNITY_WRITE_ENABLED: z.string().optional().transform(parseCommunityWriteEnabled),
  // /api/v1 の 1 ユーザー・1 分あたりの上限(既定 120、'0' で無効。config/apiRateLimit.ts)。
  API_RATE_LIMIT_PER_MINUTE: z.string().optional().transform(parseApiRateLimitPerMinute),
});

export type Env = z.infer<typeof envSchema>;

export function loadEnv(source: NodeJS.ProcessEnv = process.env): Env {
  const result = envSchema.safeParse(source);
  if (!result.success) {
    const issues = result.error.issues.map((issue) => `  - ${issue.path.join('.')}: ${issue.message}`).join('\n');
    throw new Error(`Invalid environment configuration:\n${issues}`);
  }
  return result.data;
}
