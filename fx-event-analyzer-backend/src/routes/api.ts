import type { FastifyInstance } from 'fastify';
import { registerAuth } from '../auth/plugin.js';
import { registerApiRateLimit } from '../plugins/apiRateLimit.js';
import { registerAccountRoutes } from './account.js';
import { registerSettingsRoutes } from './settings.js';
import { registerSubscriptionRoutes } from './subscription.js';
import { registerEntitlementsRoutes } from './entitlements.js';
import { registerIndicatorRoutes } from './indicators.js';
import { registerEventRoutes } from './events.js';
import { registerHistoricalRoutes } from './historical.js';
import { registerSearchRoutes } from './search.js';
import { registerHomeRoutes } from './home.js';
import { registerSpeechRoutes } from './speeches.js';
import { registerCalendarRoutes } from './calendar.js';
import { registerFxPairRoutes } from './fxPairs.js';
import { registerMarketAnalysisRoutes } from './marketAnalysis.js';
import { registerNotificationRoutes } from './notifications.js';
import { registerSupportRoutes } from './support.js';
import { registerRateAlertRoutes } from './rateAlerts.js';
import { registerPriceBandRoutes } from './priceBands.js';
import { registerTechnicalRoutes } from './technical.js';
import { registerReactionAnalysisRoutes } from './reactionAnalysis.js';
import { registerCommunityPostRoutes } from './communityPosts.js';
import { registerCommunityAccessRoutes } from './communityAccess.js';
import { registerCommunityNoticeRoutes } from './communityNotices.js';
import { registerCommunityPollRoutes } from './communityPolls.js';
import { registerCommunityRankingRoutes } from './communityRankings.js';
import { registerCommunityFilterRoutes } from './communityFilters.js';
import { registerCommunityModerationRoutes } from './communityModeration.js';

/**
 * Everything under /api/v1 requires a valid Supabase Auth JWT — Home /
 * Indicators / Search / Account / Subscription / Entitlement APIs are
 * "authenticated, but no specific feature_code required" per api-design.md
 * §27.1; endpoint-specific Entitlement checks happen inside each route.
 */
export async function registerApiRoutes(app: FastifyInstance): Promise<void> {
  registerAuth(app, app.env.SUPABASE_URL);
  // After auth (keyed by user id); before every route.
  registerApiRateLimit(app, { limit: app.env.API_RATE_LIMIT_PER_MINUTE });

  await app.register(registerAccountRoutes);
  await app.register(registerSettingsRoutes);
  await app.register(registerSubscriptionRoutes);
  await app.register(registerEntitlementsRoutes);
  await app.register(registerIndicatorRoutes);
  await app.register(registerEventRoutes);
  await app.register(registerHistoricalRoutes);
  await app.register(registerSearchRoutes);
  await app.register(registerHomeRoutes);
  await app.register(registerSpeechRoutes);
  await app.register(registerCalendarRoutes);
  await app.register(registerFxPairRoutes);
  await app.register(registerMarketAnalysisRoutes);
  await app.register(registerNotificationRoutes);
  await app.register(registerSupportRoutes);
  await app.register(registerRateAlertRoutes);
  await app.register(registerTechnicalRoutes);
  await app.register(registerPriceBandRoutes);
  await app.register(registerReactionAnalysisRoutes);
  await app.register(registerCommunityPostRoutes);
  await app.register(registerCommunityNoticeRoutes);
  await app.register(registerCommunityPollRoutes);
  await app.register(registerCommunityRankingRoutes);
  await app.register(registerCommunityFilterRoutes);
  // WRITE-GUARD COMPOSITION POINT. The hooks run in registration order, so the order of these two lines is the contract:
  // the kill switch (B5, registered by registerCommunityModerationRoutes) FIRST, the beta allow-list (B10b, registered by
  // registerCommunityAccessRoutes) SECOND. When both would deny, the response is 503 WRITES_PAUSED, not 403 NOT_INVITED.
  // tests/routes/communityWriteGuardOrder.test.ts fails if this order changes.
  await app.register(registerCommunityModerationRoutes);
  await app.register(registerCommunityAccessRoutes);
}
