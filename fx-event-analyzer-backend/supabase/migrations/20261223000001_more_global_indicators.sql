-- 追加の指標マスタ(オーナー指示 2026-12-22「指標を増やす」。システムが自分で取り込みを完了する):
--   JP_UNEMPLOYMENT_RATE(日本失業率)、JP_GDP(日本GDP)、EU_GDP(ユーロ圏GDP)、US_CONSUMER_SENTIMENT(米ミシガン大学消費者信頼感指数)、
--   GB_BOE_RATE(BoE政策金利)、AU_RBA_RATE(RBA政策金利)、CA_BOC_RATE(BoC政策金利)。
--
-- これらの行が無い間は、ingest:more-global-schedules ジョブは、その指標の表を economic_indicators has no <CODE> row として
-- エラーにして何も書かないだけ(ほかの表・既存の指標には影響しない)。
--
-- 発表日程は src/ingestion/mappings/moreGlobalSchedules.ts(2026-12-22 に公式ページで確認した日付だけの表。出典 URL は表に記載)。
-- 値(結果・政策金利の決定値)はこの migration・日程のジョブのいずれも入れない。政策金利の履歴は policy_rates
-- (migration 20261214000001。ingest:policy-rates が BoE・BoC を入れる。RBA は公式の履歴が Excel のみで未取り込み)。
-- 政策金利3指標の表示名は indicator-display-names.md の「政策金利は機関名を残す」に従う。
-- 説明・見方は事実と一般的な見方だけ(売買の助言・値動きの断定はしない)。
--
-- 関連の通貨ペア(今あるペアのみ): 日本 USDJPY 1・EURJPY 2、ユーロ圏 EURUSD 1・EURJPY 2、米国 USDJPY 1・EURUSD 2、
-- 英国 GBPUSD 1・GBPJPY 2、豪州 AUDUSD 1・AUDJPY 2、カナダ CADJPY 1(CAD は CADJPY だけ)。
-- 何度流しても同じ結果になる(code・(indicator_id, fx_pair_id) の一意制約で、既にある行は変えない)。
-- 戻し方: その指標の economic_events が無いことを確かめてから、indicator_fx_pairs → economic_indicators の順に消す。

insert into economic_indicators (code, name, name_en, display_name, country_code, currency_code, importance, description, key_points, frequency, unit, source, source_url, favorable_direction, market_view_above, market_view_below) values
  ('JP_UNEMPLOYMENT_RATE', '日本完全失業率', 'Japan Unemployment Rate', '失業率', 'JP', 'JPY', 'MEDIUM',
    '日本の完全失業率(季節調整値)です。総務省統計局が「労働力調査」として毎月公表し、日本の雇用情勢を示します。',
    array['日本の雇用情勢を把握できる', '総務省統計局が毎月公表する', '日銀の金融政策判断の材料になる'],
    'MONTHLY', '%', '総務省統計局', 'https://www.stat.go.jp/data/roudou/', 'LOWER_IS_POSITIVE',
    '日本の失業率が予想を上回ると、雇用の弱さから金融引き締めが遠のくとの見方が強まり、円が売られやすいとされる。',
    '日本の失業率が予想を下回ると、雇用の底堅さから金融引き締めが意識され、円が買われやすいとされる。'),
  ('JP_GDP', '日本GDP(国内総生産、前期比年率)', 'Japan Gross Domestic Product', 'GDP', 'JP', 'JPY', 'HIGH',
    '日本のGDPは、日本で一定期間につくられたモノやサービスの価値の合計が、前の四半期から年率で何パーセント増減したかを示す指標です。内閣府が四半期ごとに1次速報・2次速報として公表し、景気の全体像を見る最も基本的な材料です。',
    array['日本景気の全体像を示す', '1次速報・2次速報の2回発表される', '日銀の金融政策判断に影響する'],
    'QUARTERLY', '%', '内閣府 経済社会総合研究所', 'https://www.esri.cao.go.jp/jp/sna/menu.html', 'HIGHER_IS_POSITIVE',
    '日本のGDPが予想を上回ると、景気の底堅さから金融引き締めが意識され、円が買われやすいとされる。',
    '日本のGDPが予想を下回ると、景気の減速から金融緩和の長期化が意識され、円が売られやすいとされる。'),
  ('EU_GDP', 'ユーロ圏GDP(国内総生産、前期比)', 'Euro Area Gross Domestic Product', 'GDP', 'EU', 'EUR', 'HIGH',
    'ユーロ圏のGDPは、ユーロ圏で一定期間につくられたモノやサービスの価値の合計が、前の四半期から何パーセント増減したかを示す指標です。Eurostat(欧州連合統計局)が四半期の終了から約30日後に速報(プレリミナリー・フラッシュ)として公表します。',
    array['ユーロ圏景気の全体像を示す', '速報から確報まで複数回に分けて発表される', 'ECBの金融政策判断に影響する'],
    'QUARTERLY', '%', 'Eurostat', 'https://ec.europa.eu/eurostat/web/national-accounts', 'HIGHER_IS_POSITIVE',
    'ユーロ圏のGDPが予想を上回ると、景気の底堅さから利下げが遠のくとの見方が強まり、ユーロが買われやすいとされる。',
    'ユーロ圏のGDPが予想を下回ると、景気の減速から利下げが意識され、ユーロが売られやすいとされる。'),
  ('US_CONSUMER_SENTIMENT', '米ミシガン大学消費者信頼感指数', 'University of Michigan Consumer Sentiment', 'ミシガン大学消費者信頼感指数', 'US', 'USD', 'MEDIUM',
    'ミシガン大学消費者信頼感指数は、米国の消費者に景況感や物価の見通しを聞いて指数にしたものです。毎月、速報(プレリミナリー)と確報が発表され、個人消費の先行きを見る材料として注目されます。',
    array['米国の個人消費の先行きを映す', '速報と確報の2回発表される', '物価の見通しの調査も含まれる'],
    'MONTHLY', 'ポイント', 'University of Michigan, Surveys of Consumers', 'https://www.sca.isr.umich.edu/', 'HIGHER_IS_POSITIVE',
    '米消費者信頼感指数が予想を上回ると、個人消費の底堅さから利下げが遠のくとの見方が強まり、ドルが買われやすいとされる。',
    '米消費者信頼感指数が予想を下回ると、個人消費の弱まりから利下げが意識され、ドルが売られやすいとされる。'),
  ('GB_BOE_RATE', 'BoE政策金利', 'Bank of England Interest Rate Decision', 'BoE政策金利', 'GB', 'GBP', 'HIGH',
    'イングランド銀行(BoE)の金融政策委員会(MPC)が決定する政策金利(Bank Rate)です。英国の金融政策の方向性を示し、会合の日に決定が公表されます。',
    array['英国の金融政策の方向性がわかる', '金融政策委員会(MPC)が決定する', '会合の日程は年ごとに公表される'],
    'IRREGULAR', '%', 'Bank of England', 'https://www.bankofengland.co.uk/monetary-policy/upcoming-mpc-dates', 'NEUTRAL',
    'BoEの政策金利が予想より高い水準に決まると、金融引き締めが続くとの見方が強まり、ポンドが買われやすいとされる。',
    'BoEの政策金利が予想より低い水準に決まると、金融緩和的な姿勢が意識され、ポンドが売られやすいとされる。'),
  ('AU_RBA_RATE', 'RBA政策金利', 'Reserve Bank of Australia Cash Rate Decision', 'RBA政策金利', 'AU', 'AUD', 'HIGH',
    'オーストラリア準備銀行(RBA)の金融政策理事会が決定する政策金利(キャッシュレート目標)です。豪州の金融政策の方向性を示し、会合の2日目に決定が公表されます。',
    array['豪州の金融政策の方向性がわかる', '会合は2日間で、決定は2日目に公表される', '会合の日程は年ごとに公表される'],
    'IRREGULAR', '%', 'Reserve Bank of Australia', 'https://www.rba.gov.au/schedules-events/board-meeting-schedules.html', 'NEUTRAL',
    'RBAの政策金利が予想より高い水準に決まると、金融引き締めが続くとの見方が強まり、豪ドルが買われやすいとされる。',
    'RBAの政策金利が予想より低い水準に決まると、金融緩和的な姿勢が意識され、豪ドルが売られやすいとされる。'),
  ('CA_BOC_RATE', 'BoC政策金利', 'Bank of Canada Interest Rate Decision', 'BoC政策金利', 'CA', 'CAD', 'HIGH',
    'カナダ銀行(BoC)が決定する政策金利(翌日物金利の誘導目標)です。カナダの金融政策の方向性を示し、あらかじめ公表された日程で決定が公表されます。',
    array['カナダの金融政策の方向性がわかる', '決定の日程は年ごとに公表される', '四半期ごとに金融政策報告が同時に公表される回がある'],
    'IRREGULAR', '%', 'Bank of Canada', 'https://www.bankofcanada.ca/core-functions/monetary-policy/key-interest-rate/', 'NEUTRAL',
    'BoCの政策金利が予想より高い水準に決まると、金融引き締めが続くとの見方が強まり、カナダドルが買われやすいとされる。',
    'BoCの政策金利が予想より低い水準に決まると、金融緩和的な姿勢が意識され、カナダドルが売られやすいとされる。')
on conflict (code) do nothing;

insert into indicator_fx_pairs (indicator_id, fx_pair_id, priority)
select i.id, p.id, v.priority
from (values
  ('JP_UNEMPLOYMENT_RATE', 'USDJPY', 1), ('JP_UNEMPLOYMENT_RATE', 'EURJPY', 2),
  ('JP_GDP', 'USDJPY', 1), ('JP_GDP', 'EURJPY', 2),
  ('EU_GDP', 'EURUSD', 1), ('EU_GDP', 'EURJPY', 2),
  ('US_CONSUMER_SENTIMENT', 'USDJPY', 1), ('US_CONSUMER_SENTIMENT', 'EURUSD', 2),
  ('GB_BOE_RATE', 'GBPUSD', 1), ('GB_BOE_RATE', 'GBPJPY', 2),
  ('AU_RBA_RATE', 'AUDUSD', 1), ('AU_RBA_RATE', 'AUDJPY', 2),
  ('CA_BOC_RATE', 'CADJPY', 1)
) as v(code, symbol, priority)
join economic_indicators i on i.code = v.code
join fx_pairs p on p.symbol = v.symbol
on conflict (indicator_id, fx_pair_id) do nothing;
