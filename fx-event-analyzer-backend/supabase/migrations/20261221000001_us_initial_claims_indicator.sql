-- 米国新規失業保険申請件数(US_INITIAL_CLAIMS、週次)の指標マスタ(オーナー指示 2026-12-21「システムが自分で取り込みを
-- 完了する」)。
--
-- この行が無い間は、ingest:initial-claims-schedule ジョブはこの指標を economic_indicators has no US_INITIAL_CLAIMS row
-- としてエラーにするだけ(既存の指標には影響しない)。
--
-- 発表日程は規則から決定的に生成する(src/ingestion/mappings/initialClaimsSchedule.ts: 毎週木曜 08:30 America/New_York、
-- 木曜が連邦の祝日なら水曜)。値(件数)はこの migration・ジョブのいずれも入れない。
--
-- economic_indicators.frequency の check は MONTHLY / QUARTERLY / IRREGULAR のみだったため、週次の WEEKLY を許す形に
-- 広げる(既存の行・値は変わらない。iOS の頻度表示 frequencyLabel は WEEKLY(週1回)に対応済み)。名前は PostgreSQL の
-- 既定名 economic_indicators_frequency_check。何度流しても同じ結果になる(drop if exists → add、行は on conflict do nothing)。
-- 戻し方: この指標の economic_events が無いことを確かめてから、indicator_fx_pairs → economic_indicators の順に消す。
-- check を戻すのは WEEKLY の行が無くなってから。

alter table economic_indicators drop constraint if exists economic_indicators_frequency_check;
alter table economic_indicators
  add constraint economic_indicators_frequency_check check (frequency in ('WEEKLY', 'MONTHLY', 'QUARTERLY', 'IRREGULAR'));

insert into economic_indicators (code, name, name_en, display_name, country_code, currency_code, importance, description, key_points, frequency, unit, source, source_url, favorable_direction, market_view_above, market_view_below) values
  ('US_INITIAL_CLAIMS', '米新規失業保険申請件数', 'Initial Jobless Claims', '米新規失業保険申請件数', 'US', 'USD', 'MEDIUM',
    '米新規失業保険申請件数は、米国で失業保険を新たに申請した人の数を週ごとに示す指標です。雇用情勢の変化をいち早く映すため、毎週木曜に発表され、雇用統計の先行材料として注目されます。',
    array['雇用情勢の変化を週次で把握できる', '雇用統計の先行材料になる', 'FRBの金融政策判断に影響する'],
    'WEEKLY', '件', 'U.S. Department of Labor', 'https://www.dol.gov/ui/data.pdf', 'LOWER_IS_POSITIVE',
    '米新規失業保険申請件数が予想を上回ると、雇用の弱まりから利下げが意識され、ドルが売られやすいとされる。',
    '米新規失業保険申請件数が予想を下回ると、雇用の底堅さから利下げが遠のくとの見方が強まり、ドルが買われやすいとされる。')
on conflict (code) do nothing;

insert into indicator_fx_pairs (indicator_id, fx_pair_id, priority)
select i.id, p.id, v.priority
from (values
  ('US_INITIAL_CLAIMS', 'USDJPY', 1), ('US_INITIAL_CLAIMS', 'EURUSD', 2)
) as v(code, symbol, priority)
join economic_indicators i on i.code = v.code
join fx_pairs p on p.symbol = v.symbol
on conflict (indicator_id, fx_pair_id) do nothing;
