-- 政策金利の汎用テーブル(市場分析 R4a。HQ/オーナー指示 2026-12-14「日銀・ECB の政策金利の決定と履歴の取り込み」)。
--
-- 1行 = 「ある国・地域の、ある種類の政策金利が、ある日から、その値になった」という事実 1 つ(変更点)。
-- 値は公式の取得元の系列をそのまま入れる(日銀: 時系列統計データ検索サイト API、ECB: ECB Data Portal の SDMX API)。
-- 推定値・補間値・他の金利からの計算値は入れない(列 source_series に取得元の系列の識別子を必ず残す)。
-- 価格・確率・AI 由来の値も入れない。
--
-- rate_type の意味(country_code ごと。型の追加は CHECK を変えずに行える text):
--   EU: DFR = 預金ファシリティ金利(ECB の主要政策金利), MRO = 主要リファイナンス・オペ(固定金利)金利, MLF = 限界貸付ファシリティ金利
--   JP: BASIC_LOAN_RATE = 基準割引率および基準貸付利率(日銀の時系列 API で構造化されて取れる公式の系列)。
--       日銀の「無担保コールレート(オーバーナイト物)の誘導目標」は構造化された公式の系列が無く(公表文の PDF のみ)、
--       この表には入れていない(基準貸付利率から差し引いて作らない)。
--   US: この表には入れない(FOMC は fomc_policy_decisions を使う)。
--
-- effective_on = その値が有効になった日(取得元の系列の日付。決定の公表日ではない)。
-- 値は書いたら変えない・消さない(下のトリガー)。同じ (country_code, rate_type, effective_on) は 1 行だけ。
-- 取得元が後日、過去の値を直したときは、取り込みジョブが食い違いとして記録する(行は変えない。人が確認して直す)。
--
-- 直接の読み取りの禁止(community の表・fomc_policy_decisions と同じ): RLS は有効、ポリシーなし、
-- anon / authenticated / PUBLIC の権限をすべて取り消す。Backend は service_role で SELECT・INSERT する。
--
-- 何度流しても安全(create ... if not exists・制約/トリガー/関数は create or replace・権限は冪等)。
-- 表があるのに列が違うときは止める(下の確認)。
--
-- down 用 SQL(DEV に適用した後にだけ使う。この migration のファイルには含めない。API のコードを先に戻すこと —
-- GET /market-analysis/pairs/{symbol} は、この表が無いと政策金利を「欠損(取り込み前)」として返す):
--   drop trigger if exists trg_prevent_policy_rate_mutation on policy_rates;
--   drop function if exists prevent_policy_rate_mutation();
--   drop table if exists policy_rates;

create table if not exists policy_rates (
  id uuid primary key default gen_random_uuid(),
  -- economic_indicators.country_code と同じ表記('JP' / 'EU' ...)。
  country_code text not null,
  rate_type text not null,
  -- この値が有効になった最初の日(取得元の系列の日付)。
  effective_on date not null,
  -- 政策金利(%)。マイナス金利があるので下限は -5。
  rate_percent numeric(7, 4) not null,
  -- 出典の表示名・取得に使った URL・取得元の系列の識別子(例: 'FM.B.U2.EUR.4F.KR.DFR.LEV' / 'IR01:MADR1Z@D')。
  source text not null,
  source_url text not null,
  source_series text not null,
  fetched_at timestamptz not null,
  created_at timestamptz not null default now(),
  constraint policy_rates_country_code_check check (country_code ~ '^[A-Z]{2}$'),
  constraint policy_rates_rate_type_check check (rate_type ~ '^[A-Z][A-Z0-9_]{1,31}$'),
  constraint policy_rates_rate_check check (rate_percent >= -5 and rate_percent <= 50),
  constraint policy_rates_unique_change unique (country_code, rate_type, effective_on)
);

-- 表が先にあった場合の確認(列の名前・型・NOT NULL が期待と違えば止める。何も変えない)。
do $$
declare
  actual_columns text;
begin
  select string_agg(format('%s %s %s', a.attname, format_type(a.atttypid, a.atttypmod), a.attnotnull::text), ', ' order by a.attnum)
    into actual_columns
    from pg_attribute a
    where a.attrelid = 'public.policy_rates'::regclass and a.attnum > 0 and not a.attisdropped;
  if actual_columns is distinct from
    'id uuid true, country_code text true, rate_type text true, effective_on date true, rate_percent numeric(7,4) true, '
    'source text true, source_url text true, source_series text true, fetched_at timestamp with time zone true, '
    'created_at timestamp with time zone true' then
    raise exception 'policy_rates: columns differ from this migration (stopped). actual: %', actual_columns;
  end if;
end;
$$;

create index if not exists idx_policy_rates_lookup on policy_rates (country_code, rate_type, effective_on desc);

comment on table policy_rates is
  '政策金利の変更点(公式の取得元の系列そのまま。推定値なし)。値は不変(trg_prevent_policy_rate_mutation)。US の FOMC は fomc_policy_decisions。';
comment on column policy_rates.effective_on is 'その値が有効になった最初の日(取得元の系列の日付。決定の公表日ではない)。';
comment on column policy_rates.source_series is '取得元の系列の識別子(ECB: SDMX の key、日銀: <DB>:<系列コード>)。';

create or replace function prevent_policy_rate_mutation()
returns trigger as $$
begin
  raise exception 'policy_rates: a recorded value is immutable (% % %)', old.country_code, old.rate_type, old.effective_on;
end;
$$ language plpgsql;

do $$
begin
  if not exists (
    select 1 from pg_trigger
      where tgrelid = 'public.policy_rates'::regclass and tgname = 'trg_prevent_policy_rate_mutation'
  ) then
    create trigger trg_prevent_policy_rate_mutation
      before update or delete on policy_rates
      for each row
      execute function prevent_policy_rate_mutation();
  end if;
end;
$$;

-- RLS: 有効。ポリシーは作らない。anon / authenticated / PUBLIC の権限をすべて取り消す(Supabase は新しい表に既定で ALL を与える)。
alter table policy_rates enable row level security;
revoke all on table policy_rates from public, anon, authenticated;
grant select, insert on table policy_rates to service_role;

revoke all on function prevent_policy_rate_mutation() from public, anon, authenticated;

-- 最後の確認: RLS が有効、ポリシーが無い、anon / authenticated は何もできない、service_role は SELECT・INSERT できる。
do $$
declare
  r text;
  priv text;
begin
  if not (select relrowsecurity from pg_class where oid = 'public.policy_rates'::regclass) then
    raise exception 'policy_rates: RLS is not enabled (stopped)';
  end if;
  if exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'policy_rates') then
    raise exception 'policy_rates: a policy exists (stopped)';
  end if;
  foreach r in array array['anon', 'authenticated'] loop
    foreach priv in array array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER'] loop
      if has_table_privilege(r, 'public.policy_rates', priv) then
        raise exception 'policy_rates: % still has % (stopped)', r, priv;
      end if;
    end loop;
  end loop;
  foreach priv in array array['SELECT', 'INSERT'] loop
    if not has_table_privilege('service_role', 'public.policy_rates', priv) then
      raise exception 'policy_rates: service_role cannot % (stopped)', priv;
    end if;
  end loop;
end;
$$;
