import { describe, expect, it } from 'vitest';
import { loadEnv } from '../../src/config/env.js';
import { parsePriceBandRealEnabled } from '../../src/config/priceBandReal.js';

const required = { SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_SERVICE_ROLE_KEY: 'service-role-key' };

describe('PRICE_BAND_REAL_ENABLED', () => {
  it("is enabled only by the exact string 'true'", () => {
    expect(parsePriceBandRealEnabled('true')).toBe(true);
    for (const v of [undefined, '', 'false', 'TRUE', '1', 'yes', ' true']) {
      expect(parsePriceBandRealEnabled(v), String(v)).toBe(false);
    }
  });

  it('loadEnv defaults to false and is independent of the other price flags', () => {
    expect(loadEnv(required).PRICE_BAND_REAL_ENABLED).toBe(false);
    const on = loadEnv({ ...required, PRICE_BAND_REAL_ENABLED: 'true' });
    expect(on.PRICE_BAND_REAL_ENABLED).toBe(true);
    expect(on.PRICE_FEATURES_ENABLED).toBe(false);
    expect(on.TECHNICAL_ANALYSIS_ENABLED).toBe(false);
  });
});
