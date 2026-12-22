import Fastify, { type FastifyInstance } from 'fastify';
import type { SupabaseClient } from '@supabase/supabase-js';
import type { Env } from './config/env.js';
import { createWriteModeResolver, type WriteModeResolver } from './domain/communityWriteMode.js';
import { setFreeLimitsEnforced } from './domain/planLimits.js';
import { createGitHubBugIssueCreator, type BugIssueCreator } from './integrations/githubIssues.js';
import { createQualityReader, type QualityReader } from './ingestion/quality/reader.js';
import { TECHNICAL_RIGHTS_LEDGER } from './domain/technical/rightsRegistry.js';
import type { RightsLedgerEntry } from './domain/technical/rightsLedger.js';
import { registerErrorHandler } from './plugins/errorHandler.js';
import { createStatusReader } from './repositories/dataQualityRepository.js';
import type { StatusReader } from './ingestion/systemStatus.js';
import { readWriteModeSetting } from './repositories/communitySettingsRepository.js';
import { registerApiRoutes } from './routes/api.js';
import { registerCommunityAdminRoutes } from './routes/communityAdmin.js';
import { registerCommunityAllowlistAdminRoutes } from './routes/communityAllowlistAdmin.js';
import { registerQualityReportRoutes } from './routes/qualityReport.js';
import { registerStatusRoutes } from './routes/status.js';
import { registerSpeakerPhotoRoutes } from './routes/speakerPhotos.js';
import { APPLE_ROOT_CA_G3_PEM } from './storekit/appleRootCertificates.js';
import { createSignedDataVerifier, type SignedDataVerifier } from './storekit/signedDataVerifier.js';

export interface BuildAppOptions {
  env: Env;
  supabase: SupabaseClient;
  /** Disable Fastify's own request logging in tests to keep output quiet. */
  logger?: boolean;
  /** Verifies App Store signed data. Defaults to the pinned Apple root;
   * tests pass a verifier that trusts their own test root instead. */
  signedDataVerifier?: SignedDataVerifier;
  /** fetch used for GitHub Issue creation (SCR-020 bug reports). Defaults
   * to the global fetch; tests pass a fake so nothing reaches GitHub. */
  githubFetch?: typeof fetch;
  /** fetch used for Sign in with Apple token revocation. Defaults to the
   * global fetch; tests pass a fake so nothing reaches Apple. */
  appleFetch?: typeof fetch;
  /** GET /api/v1/quality-report (HQ判断 2026-10-17). Defaults to a real
   * QualityReader over `supabase`; tests pass a fake so no DB is needed. */
  qualityReader?: QualityReader;
  /** Data rights ledger for GET /fx-pairs/{id}/technical. Defaults to the real registry (all 'unconfirmed');
   * tests pass a confirmed fake ledger. */
  technicalRightsLedger?: readonly RightsLedgerEntry[];
  /** GET /status. Defaults to a real reader over `supabase`; tests pass a fake. */
  statusReader?: StatusReader;
  /** Clock for GET /status (tests). */
  statusNow?: () => Date;
  /** Git commit of this deploy (default: RENDER_GIT_COMMIT). */
  commit?: string;
}

export function buildApp(options: BuildAppOptions): FastifyInstance {
  const app = Fastify({
    logger: options.logger ?? { level: options.env.LOG_LEVEL },
  });

  app.decorate('supabase', options.supabase);
  app.decorate('env', options.env);
  app.decorate('technicalRightsLedger', options.technicalRightsLedger ?? TECHNICAL_RIGHTS_LEDGER);
  // FREE の上限を適用するか(既定 false = 1.0 は外す)。planLimitsFor が見る。
  setFreeLimitsEnforced(options.env.FREE_LIMITS_ENFORCED);
  // Kill switch for 『みんなの分析』 writes (B5): community_settings.write_mode with a short cache, COMMUNITY_WRITE_ENABLED as
  // the last-resort override. One resolver per app; the /api/v1 write hook and the /admin kill-switch route share it.
  app.decorate(
    'communityWriteMode',
    createWriteModeResolver({
      read: () => readWriteModeSetting(options.supabase),
      envEnabled: options.env.COMMUNITY_WRITE_ENABLED,
      onReadFailure: (error) =>
        app.log.error(
          { event: 'community_write_mode_read_failed', err: error instanceof Error ? error.message : 'error' },
          'write_mode read failed',
        ),
    }),
  );
  app.decorate('appleFetch', options.appleFetch);
  app.decorate('signedDataVerifier', options.signedDataVerifier ?? createSignedDataVerifier(APPLE_ROOT_CA_G3_PEM));
  app.decorate(
    'bugIssueCreator',
    createGitHubBugIssueCreator({
      token: options.env.GITHUB_ISSUES_TOKEN,
      repo: options.env.GITHUB_ISSUES_REPO,
      fetch: options.githubFetch,
    }),
  );

  registerErrorHandler(app);

  app.get('/health', () => ({ status: 'ok' }));
  registerStatusRoutes(app, {
    reader: options.statusReader ?? createStatusReader(options.supabase),
    commit: options.commit ?? process.env.RENDER_GIT_COMMIT,
    now: options.statusNow,
  });

  app.register(registerApiRoutes, { prefix: '/api/v1' });
  // Operator API (B5): a sibling context with its own authentication (owner secret header), outside the JWT hook.
  app.register(registerCommunityAdminRoutes, { prefix: '/admin' });
  // Beta allow-list admin (B10b-2): same authentication, its own context.
  app.register(registerCommunityAllowlistAdminRoutes, { prefix: '/admin' });
  // Public (no JWT): a sibling context, so registerApiRoutes' auth hook does not apply.
  app.register(
    (photos, _options, done) => {
      registerSpeakerPhotoRoutes(photos);
      registerQualityReportRoutes(photos, {
        reader: options.qualityReader ?? createQualityReader(options.supabase),
      });
      done();
    },
    { prefix: '/api/v1' },
  );

  return app;
}

declare module 'fastify' {
  interface FastifyInstance {
    supabase: SupabaseClient;
    env: Env;
    technicalRightsLedger: readonly RightsLedgerEntry[];
    appleFetch: typeof fetch | undefined;
    signedDataVerifier: SignedDataVerifier;
    /** Kill switch resolver (community_settings.write_mode + COMMUNITY_WRITE_ENABLED). */
    communityWriteMode: WriteModeResolver;
    /** Resolves null when GITHUB_ISSUES_TOKEN / GITHUB_ISSUES_REPO are unset. */
    bugIssueCreator: BugIssueCreator;
  }
}
