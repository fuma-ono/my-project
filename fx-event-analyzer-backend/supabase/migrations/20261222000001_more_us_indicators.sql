-- 米国の追加指標の指標マスタ(オーナー指示 2026-12-22「指標を増やす」。システムが自分で取り込みを完了する):
--   US_ISM_MANUFACTURING(ISM製造業景況指数)、US_ISM_SERVICES(ISM非製造業景況指数)、US_GDP(米GDP)、
--   US_PCE(米PCEデフレーター)、US_CORE_PCE(米コアPCEデフレーター)、US_DURABLE_GOODS(米耐久財受注)。
--
-- これらの行が無い間は、ingest:us-more-schedules ジョブは、その指標の表を economic_indicators has no <CODE> row として
-- エラーにして何も書かないだけ(ほかの表・既存の指標には影響しない)。
--
-- 発表日程: ISM は規則から生成(第1/第3営業日 10:00 America/New_York)、GDP・PCE・コアPCE は BEA、耐久財は Census の公式日程を
-- 書き写した表(src/ingestion/mappings/usMoreSchedules.ts)。値(結果)はこの migration・ジョブのいずれも入れない。
-- 関連の通貨ペアは他の米国指標と同じ(USDJPY 1、EURUSD 2)。frequency は既存の MONTHLY / QUARTERLY。
-- 何度流しても同じ結果になる(code・(indicator_id, fx_pair_id)の一意制約で、既にある行は変えない)。
-- 戻し方: その指標の economic_events が無いことを確かめてから、indicator_fx_pairs → economic_indicators の順に消す。

insert into economic_indicators (code, name, name_en, display_name, country_code, currency_code, importance, description, key_points, frequency, unit, source, source_url, favorable_direction, market_view_above, market_view_below) values
  ('US_ISM_MANUFACTURING', '米ISM製造業景況指数', 'ISM Manufacturing PMI', 'ISM製造業景況指数', 'US', 'USD', 'HIGH',
    'ISM製造業景況指数は、米国の製造業の購買担当者に景況感を聞いて指数にしたものです。50が景気の拡大と縮小の分かれ目で、毎月の最初の営業日に発表され、米国景気の先行きを見る材料として注目されます。',
    array['50が景気拡大と縮小の分かれ目', '米国景気の先行きを早く映す', 'FRBの金融政策判断に影響する'],
    'MONTHLY', 'ポイント', 'Institute for Supply Management', 'https://www.ismworld.org/supply-management-news-and-reports/reports/ism-pmi-reports/', 'HIGHER_IS_POSITIVE',
    '米ISM製造業景況指数が予想を上回ると、製造業の底堅さから利下げが遠のくとの見方が強まり、ドルが買われやすいとされる。',
    '米ISM製造業景況指数が予想を下回ると、製造業の弱まりから利下げが意識され、ドルが売られやすいとされる。'),
  ('US_ISM_SERVICES', '米ISM非製造業景況指数', 'ISM Services PMI', 'ISM非製造業景況指数', 'US', 'USD', 'HIGH',
    'ISM非製造業景況指数は、米国のサービス業の購買担当者に景況感を聞いて指数にしたものです。50が景気の拡大と縮小の分かれ目で、毎月の第3営業日に発表されます。米国経済の大半を占めるサービス業の動きがわかります。',
    array['50が景気拡大と縮小の分かれ目', 'GDPの大半を占めるサービス業の動きがわかる', 'FRBの金融政策判断に影響する'],
    'MONTHLY', 'ポイント', 'Institute for Supply Management', 'https://www.ismworld.org/supply-management-news-and-reports/reports/ism-pmi-reports/', 'HIGHER_IS_POSITIVE',
    '米ISM非製造業景況指数が予想を上回ると、サービス業の底堅さから利下げが遠のくとの見方が強まり、ドルが買われやすいとされる。',
    '米ISM非製造業景況指数が予想を下回ると、サービス業の弱まりから利下げが意識され、ドルが売られやすいとされる。'),
  ('US_GDP', '米国GDP(国内総生産、前期比年率)', 'Gross Domestic Product', '米GDP', 'US', 'USD', 'HIGH',
    '米GDPは、米国で一定期間につくられたモノやサービスの価値の合計が、前の四半期から年率で何パーセント増減したかを示す指標です。速報値・改定値・確報値の3回に分けて発表され、景気の全体像を見る最も基本的な材料です。',
    array['米国景気の全体像を示す', '速報・改定・確報の3回発表される', 'FRBの金融政策判断に影響する'],
    'QUARTERLY', '%', 'U.S. Bureau of Economic Analysis', 'https://www.bea.gov/data/gdp/gross-domestic-product', 'HIGHER_IS_POSITIVE',
    '米GDPが予想を上回ると、景気の底堅さから利下げが遠のくとの見方が強まり、ドルが買われやすいとされる。',
    '米GDPが予想を下回ると、景気の減速から利下げが意識され、ドルが売られやすいとされる。'),
  ('US_PCE', '米国PCEデフレーター(前年比)', 'PCE Price Index', '米PCEデフレーター', 'US', 'USD', 'HIGH',
    '米PCEデフレーターは、米国の個人消費支出の物価が前年からどれだけ上がったかを示す指標です。FRBが物価目標(2%)の判断に使う指標として知られ、個人所得・支出と同時に発表されます。',
    array['FRBが物価目標の判断に使う', '個人所得・支出と同時に発表される', 'FRBの金融政策判断に影響する'],
    'MONTHLY', '%', 'U.S. Bureau of Economic Analysis', 'https://www.bea.gov/data/personal-consumption-expenditures-price-index', 'HIGHER_IS_POSITIVE',
    '米PCEデフレーターが予想を上回ると、物価の上振れから利下げが遠のくとの見方が強まり、ドルが買われやすいとされる。',
    '米PCEデフレーターが予想を下回ると、物価の落ち着きから利下げが意識され、ドルが売られやすいとされる。'),
  ('US_CORE_PCE', '米国コアPCEデフレーター(前年比)', 'Core PCE Price Index', '米コアPCEデフレーター', 'US', 'USD', 'HIGH',
    '米コアPCEデフレーターは、変動の大きい食品とエネルギーを除いた、米国の個人消費支出の物価が前年からどれだけ上がったかを示す指標です。FRBが基調的な物価を見る際に最も重視するとされます。',
    array['食品とエネルギーを除いた基調的な物価', 'FRBが最も重視する物価指標とされる', 'FRBの金融政策判断に影響する'],
    'MONTHLY', '%', 'U.S. Bureau of Economic Analysis', 'https://www.bea.gov/data/personal-consumption-expenditures-price-index-excluding-food-and-energy', 'HIGHER_IS_POSITIVE',
    '米コアPCEデフレーターが予想を上回ると、基調的な物価の上振れから利下げが遠のくとの見方が強まり、ドルが買われやすいとされる。',
    '米コアPCEデフレーターが予想を下回ると、基調的な物価の落ち着きから利下げが意識され、ドルが売られやすいとされる。'),
  ('US_DURABLE_GOODS', '米国耐久財受注(速報、前月比)', 'Durable Goods Orders', '米耐久財受注', 'US', 'USD', 'MEDIUM',
    '米耐久財受注は、自動車・機械・航空機など、3年以上使える製品の受注額が前月から何パーセント増減したかを示す指標です。企業の設備投資の動きを映し、速報として月の下旬に発表されます。',
    array['企業の設備投資の動きを映す', '変動が大きいため輸送機器を除く値も注目される', '米国景気の判断材料になる'],
    'MONTHLY', '%', 'U.S. Census Bureau', 'https://www.census.gov/manufacturing/m3/', 'HIGHER_IS_POSITIVE',
    '米耐久財受注が予想を上回ると、設備投資の底堅さから利下げが遠のくとの見方が強まり、ドルが買われやすいとされる。',
    '米耐久財受注が予想を下回ると、設備投資の弱まりから利下げが意識され、ドルが売られやすいとされる。')
on conflict (code) do nothing;

insert into indicator_fx_pairs (indicator_id, fx_pair_id, priority)
select i.id, p.id, v.priority
from (values
  ('US_ISM_MANUFACTURING', 'USDJPY', 1), ('US_ISM_MANUFACTURING', 'EURUSD', 2),
  ('US_ISM_SERVICES', 'USDJPY', 1), ('US_ISM_SERVICES', 'EURUSD', 2),
  ('US_GDP', 'USDJPY', 1), ('US_GDP', 'EURUSD', 2),
  ('US_PCE', 'USDJPY', 1), ('US_PCE', 'EURUSD', 2),
  ('US_CORE_PCE', 'USDJPY', 1), ('US_CORE_PCE', 'EURUSD', 2),
  ('US_DURABLE_GOODS', 'USDJPY', 1), ('US_DURABLE_GOODS', 'EURUSD', 2)
) as v(code, symbol, priority)
join economic_indicators i on i.code = v.code
join fx_pairs p on p.symbol = v.symbol
on conflict (indicator_id, fx_pair_id) do nothing;
