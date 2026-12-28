import 'dotenv/config';
import { loadEnv } from '../config/env.js';
import { createSupabaseClient } from '../db/supabaseClient.js';
import { assertDevTarget } from '../ingestion/devTarget.js';
import { settlePredictions } from '../services/communitySettlement.js';

/**
 * One-shot settlement of community predictions (答え合わせ). DEV database only (assertDevTarget runs before any read),
 * and it never runs unless the three switches are on (COMMUNITY_PREDICTIONS_ENABLED, COMMUNITY_GRADING_ENABLED,
 * PRICE_FEATURES_ENABLED); otherwise it prints status SKIPPED and exits 0. Idempotent: safe to run any number of times.
 *
 *   npm run jobs:settle-community-predictions
 *
 * Needs DEV_PROJECT_REF in the environment (see src/ingestion/devTarget.ts). Exit code 0 = ran or skipped, 1 = failure.
 */
async function main(): Promise<void> {
  const env = loadEnv();
  assertDevTarget({
    ...process.env,
    SUPABASE_URL: env.SUPABASE_URL,
    SUPABASE_SERVICE_ROLE_KEY: env.SUPABASE_SERVICE_ROLE_KEY,
  });
  const supabase = createSupabaseClient(env);
  const result = await settlePredictions(supabase, {
    predictionsEnabled: env.COMMUNITY_PREDICTIONS_ENABLED,
    gradingEnabled: env.COMMUNITY_GRADING_ENABLED,
    priceFeaturesEnabled: env.PRICE_FEATURES_ENABLED,
  });
  console.log(JSON.stringify({ job: 'settle-community-predictions', ...result, at: new Date().toISOString() }));
}

main().catch((error: unknown) => {
  console.error(JSON.stringify({ job: 'settle-community-predictions', error: String(error) }));
  process.exit(1);
});
