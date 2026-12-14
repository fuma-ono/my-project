/**
 * 価格帯分析の実データ経路(GET /price-bands)のサーバー側フラグ。
 *
 * 環境変数 PRICE_BAND_REAL_ENABLED が文字列 'true' のときだけ有効。未設定・空・それ以外はすべて無効(既定 OFF)。
 * 価格由来なので PRICE_FEATURES_ENABLED も true が前提で、さらにデータ源の権利の台帳(L17)が確認済みでなければ
 * フラグが true でも閉じたまま(authorization/priceBand.ts)。OFF の間、iOS は見本(架空データ)表示に戻る。
 */
export const PRICE_BAND_REAL_ENV_VAR = 'PRICE_BAND_REAL_ENABLED';

export function parsePriceBandRealEnabled(value: string | undefined): boolean {
  return value === 'true';
}
