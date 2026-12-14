import type { FastifyInstance } from 'fastify';
import { ApiError } from '../errors/ApiError.js';
import { canEnable, type Feature, missingRights } from '../domain/technical/rightsLedger.js';
import { TWELVEDATA_FREE_INTERNAL_SOURCE_ID } from '../domain/technical/rightsRegistry.js';
import { ledgerEntriesFor } from './technicalAnalysis.js';
import { priceFeaturesEnabled } from './priceFeatures.js';

/** The response carries raw candles (chartHistory) and derived bands (keyZones): both must be granted. */
export const PRICE_BAND_FEATURES: readonly Feature[] = ['chartHistory', 'keyZones'];

export function priceBandFlagsEnabled(app: FastifyInstance): boolean {
  return app.env.PRICE_BAND_REAL_ENABLED && priceFeaturesEnabled(app);
}

export function priceBandRightsGranted(app: FastifyInstance, sourceId: string): boolean {
  const entries = ledgerEntriesFor(app, sourceId);
  return PRICE_BAND_FEATURES.every((f) => canEnable(f, entries));
}

/** What GET /entitlements reports: flags AND rights, i.e. "the route would answer 200". */
export function priceBandRealAvailable(app: FastifyInstance): boolean {
  return priceBandFlagsEnabled(app) && priceBandRightsGranted(app, TWELVEDATA_FREE_INTERNAL_SOURCE_ID);
}

/** Flag gate: 404 NOT_FOUND before any permission / DB access (no new error code). */
export function requirePriceBandReal(app: FastifyInstance): void {
  if (!priceBandFlagsEnabled(app)) throw ApiError.notFound();
}

/** Rights gate: 403 DATA_RIGHTS_UNCONFIRMED (static ledger, no DB read). */
export function requirePriceBandRights(app: FastifyInstance, sourceId: string): void {
  if (priceBandRightsGranted(app, sourceId)) return;
  const entries = ledgerEntriesFor(app, sourceId);
  const missing =
    entries.length === 0
      ? [`${sourceId}:*`]
      : [...new Set(PRICE_BAND_FEATURES.flatMap((f) => missingRights(f, entries)))];
  throw new ApiError('DATA_RIGHTS_UNCONFIRMED', 'Data rights for this feature are not confirmed.', { missing });
}
