-- Poke Trak database. Lives in the same Supabase project as SplitDumb and reuses its accounts
-- (app_users / sessions / auth_user), so you log in with the same username and password.
-- Safe to re-run. Tables are locked; the app only talks to the poke_* functions below,
-- and each one checks your login and only ever touches your own rows.

-- ------------------------------------------------------------- tables
-- Activity log: ripping packs, buying / selling singles, grading, etc.
create table if not exists poke_log (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references app_users(id) on delete cascade,
  happened_on date not null default current_date,
  kind text not null default 'rip',          -- rip | buy | sell | trade | grade | other
  item text not null,                         -- pack / card name
  set_name text not null default '',
  card_no text not null default '',
  grade text not null default '',             -- e.g. Raw, PSA 10
  qty int not null default 1 check (qty > 0),
  cost numeric(12,2) not null default 0,      -- total you paid
  value numeric(12,2),                        -- YOUR price for it now (for a rip: what the pulls are worth). null = not priced yet
  sold_for numeric(12,2) not null default 0,  -- total you received
  status text not null default 'holding',     -- holding | sold | gone
  source text not null default '',            -- shop / platform / person
  notes text not null default '',
  created_at timestamptz not null default now()
);

-- Sealed products you own (or owned).
create table if not exists poke_sealed (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references app_users(id) on delete cascade,
  bought_on date not null default current_date,
  product text not null,
  set_name text not null default '',
  ptype text not null default 'Booster box',  -- Booster box | ETB | Booster bundle | Pack | Collection box | Tin | Other
  lang text not null default 'EN',            -- EN | JP | CN | KR | Other
  qty int not null default 1 check (qty > 0),
  unit_cost numeric(12,2) not null default 0,
  unit_value numeric(12,2),                    -- YOUR price per unit now. null = not priced yet
  status text not null default 'holding',      -- holding | opened | sold
  sold_for numeric(12,2) not null default 0,   -- total received when sold
  source text not null default '',
  notes text not null default '',
  created_at timestamptz not null default now()
);

-- upgrade older installs: values became optional; fields that follow the spreadsheet
alter table poke_log add column if not exists price numeric(12,2) not null default 0;   -- per unit; cost = qty * price (the Subtotal)
alter table poke_log add column if not exists remarks text not null default '';
alter table poke_log alter column kind set default 'Booster';                           -- free text: Booster, NPL, PodBreak, Singles…
alter table poke_log alter column happened_on drop not null;
alter table poke_sealed add column if not exists remarks text not null default '';
alter table poke_sealed alter column bought_on drop not null;
alter table poke_sealed alter column ptype set default 'ETB';
alter table poke_log alter column value drop not null, alter column value drop default;
alter table poke_sealed alter column unit_value drop not null, alter column unit_value drop default;

create index if not exists poke_log_user_idx    on poke_log(user_id, happened_on);
create index if not exists poke_sealed_user_idx on poke_sealed(user_id, bought_on);

alter table poke_log    enable row level security;
alter table poke_sealed enable row level security;
revoke all on poke_log    from anon, authenticated;
revoke all on poke_sealed from anon, authenticated;

-- ------------------------------------------------------------- functions
create or replace function poke_load(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare uid uuid := auth_user(p_token);
begin
  return jsonb_build_object(
    'log',    coalesce((select jsonb_agg(to_jsonb(l) - 'user_id' order by l.happened_on desc nulls last, l.created_at desc) from poke_log l where l.user_id = uid), '[]'::jsonb),
    'sealed', coalesce((select jsonb_agg(to_jsonb(s) - 'user_id' order by s.bought_on desc nulls last, s.created_at desc) from poke_sealed s where s.user_id = uid), '[]'::jsonb));
end $$;

drop function if exists poke_save_log(text, jsonb);
create or replace function poke_save_log(p_token text, p_row jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare uid uuid := auth_user(p_token); r poke_log; rid uuid := nullif(p_row->>'id', '')::uuid;
  nm text := btrim(coalesce(p_row->>'item', ''));
  k text := btrim(coalesce(p_row->>'kind', ''));
  q int := greatest(1, coalesce(nullif(p_row->>'qty','')::int, 1));
  pr numeric := coalesce(nullif(p_row->>'price','')::numeric, 0);
  v numeric := nullif(btrim(coalesce(p_row->>'value','')), '')::numeric;
  d date := nullif(p_row->>'happened_on','')::date;
  st text := coalesce(nullif(p_row->>'status',''), 'holding');
begin
  if nm = '' then raise exception 'Enter the item'; end if;
  if k = '' then k := 'Other'; end if;
  if st not in ('holding','sold','gone') then raise exception 'Bad status'; end if;
  if pr < 0 or coalesce(v, 0) < 0 then raise exception 'Amounts must be 0 or more'; end if;
  if rid is null then
    insert into poke_log(user_id, happened_on, kind, item, qty, price, cost, value, sold_for, status, source, remarks, notes)
    values (uid, d, left(k, 40), left(nm, 200), q, pr, round(q * pr, 2), v, coalesce(nullif(p_row->>'sold_for','')::numeric, 0),
            st, left(btrim(coalesce(p_row->>'source','')), 120), left(coalesce(p_row->>'remarks',''), 1000), left(coalesce(p_row->>'notes',''), 2000))
    returning * into r;
  else
    update poke_log set happened_on = d, kind = left(k, 40), item = left(nm, 200), qty = q, price = pr, cost = round(q * pr, 2), value = v,
      sold_for = coalesce(nullif(p_row->>'sold_for','')::numeric, 0), status = st, source = left(btrim(coalesce(p_row->>'source','')), 120),
      remarks = left(coalesce(p_row->>'remarks',''), 1000), notes = left(coalesce(p_row->>'notes',''), 2000)
    where id = rid and user_id = uid returning * into r;
    if r.id is null then raise exception 'Entry not found'; end if;
  end if;
  return to_jsonb(r) - 'user_id';
end $$;

create or replace function poke_delete_log(p_token text, p_id uuid) returns boolean
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare uid uuid := auth_user(p_token);
begin
  delete from poke_log where id = p_id and user_id = uid;
  return found;
end $$;

drop function if exists poke_save_sealed(text, jsonb);
create or replace function poke_save_sealed(p_token text, p_row jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare uid uuid := auth_user(p_token); r poke_sealed; rid uuid := nullif(p_row->>'id', '')::uuid;
  nm text := btrim(coalesce(p_row->>'product', ''));
  k text := btrim(coalesce(p_row->>'ptype', ''));
  q int := greatest(1, coalesce(nullif(p_row->>'qty','')::int, 1));
  pr numeric := coalesce(nullif(p_row->>'unit_cost','')::numeric, 0);
  v numeric := nullif(btrim(coalesce(p_row->>'unit_value','')), '')::numeric;
  d date := nullif(p_row->>'bought_on','')::date;
  st text := coalesce(nullif(p_row->>'status',''), 'holding');
begin
  if nm = '' then raise exception 'Enter the item'; end if;
  if k = '' then k := 'Other'; end if;
  if st not in ('holding','opened','sold') then raise exception 'Bad status'; end if;
  if pr < 0 or coalesce(v, 0) < 0 then raise exception 'Amounts must be 0 or more'; end if;
  if rid is null then
    insert into poke_sealed(user_id, bought_on, product, ptype, qty, unit_cost, unit_value, status, sold_for, source, remarks, notes)
    values (uid, d, left(nm, 200), left(k, 40), q, pr, v, st, coalesce(nullif(p_row->>'sold_for','')::numeric, 0),
            left(btrim(coalesce(p_row->>'source','')), 120), left(coalesce(p_row->>'remarks',''), 1000), left(coalesce(p_row->>'notes',''), 2000))
    returning * into r;
  else
    update poke_sealed set bought_on = d, product = left(nm, 200), ptype = left(k, 40), qty = q, unit_cost = pr, unit_value = v,
      status = st, sold_for = coalesce(nullif(p_row->>'sold_for','')::numeric, 0), source = left(btrim(coalesce(p_row->>'source','')), 120),
      remarks = left(coalesce(p_row->>'remarks',''), 1000), notes = left(coalesce(p_row->>'notes',''), 2000)
    where id = rid and user_id = uid returning * into r;
    if r.id is null then raise exception 'Product not found'; end if;
  end if;
  return to_jsonb(r) - 'user_id';
end $$;

create or replace function poke_delete_sealed(p_token text, p_id uuid) returns boolean
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare uid uuid := auth_user(p_token);
begin
  delete from poke_sealed where id = p_id and user_id = uid;
  return found;
end $$;

-- Quick price update from the Holdings tab: only touches the value. Blank (null) = not priced.
create or replace function poke_set_value(p_token text, p_table text, p_id uuid, p_value numeric) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare uid uuid := auth_user(p_token); res jsonb;
begin
  if p_value is not null and p_value < 0 then raise exception 'Value must be 0 or more'; end if;
  if p_table = 'log' then
    update poke_log set value = p_value where id = p_id and user_id = uid returning to_jsonb(poke_log.*) - 'user_id' into res;
  elsif p_table = 'sealed' then
    update poke_sealed set unit_value = p_value where id = p_id and user_id = uid returning to_jsonb(poke_sealed.*) - 'user_id' into res;
  else raise exception 'Bad table'; end if;
  if res is null then raise exception 'Not found'; end if;
  return res;
end $$;

-- ------------------------------------------------------------- v3: Holdings amount + sealed sell price
-- (These later definitions replace the earlier poke_load / poke_save_sealed above when the file is run.)
create table if not exists poke_holdings (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references app_users(id) on delete cascade,
  amount numeric(12,2) not null check (amount >= 0),     -- collection value you typed in
  recorded_at timestamptz not null default now()
);
create index if not exists poke_holdings_user_idx on poke_holdings(user_id, recorded_at desc);
alter table poke_holdings enable row level security;
revoke all on poke_holdings from anon, authenticated;

alter table poke_sealed add column if not exists sell_price numeric(12,2);   -- per unit; blank = still holding

create or replace function poke_add_holding(p_token text, p_amount numeric) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare uid uuid := auth_user(p_token); r poke_holdings;
begin
  if p_amount is null or p_amount < 0 then raise exception 'Enter an amount, 0 or more'; end if;
  insert into poke_holdings(user_id, amount) values (uid, round(p_amount, 2)) returning * into r;
  return to_jsonb(r) - 'user_id';
end $$;

create or replace function poke_delete_holding(p_token text, p_id uuid) returns boolean
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare uid uuid := auth_user(p_token);
begin
  delete from poke_holdings where id = p_id and user_id = uid;
  return found;
end $$;

create or replace function poke_load(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare uid uuid := auth_user(p_token);
begin
  return jsonb_build_object(
    'log',      coalesce((select jsonb_agg(to_jsonb(l) - 'user_id' order by l.happened_on desc nulls last, l.created_at desc) from poke_log l where l.user_id = uid), '[]'::jsonb),
    'sealed',   coalesce((select jsonb_agg(to_jsonb(s) - 'user_id' order by s.bought_on desc nulls last, s.created_at desc) from poke_sealed s where s.user_id = uid), '[]'::jsonb),
    'holdings', coalesce((select jsonb_agg(to_jsonb(h) - 'user_id' order by h.recorded_at desc) from (select * from poke_holdings where user_id = uid order by recorded_at desc limit 100) h), '[]'::jsonb));
end $$;

create or replace function poke_save_sealed(p_token text, p_row jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare uid uuid := auth_user(p_token); r poke_sealed; rid uuid := nullif(p_row->>'id', '')::uuid;
  nm text := btrim(coalesce(p_row->>'product', ''));
  k text := btrim(coalesce(p_row->>'ptype', ''));
  q int := greatest(1, coalesce(nullif(p_row->>'qty','')::int, 1));
  pr numeric := coalesce(nullif(p_row->>'unit_cost','')::numeric, 0);
  sp numeric := nullif(btrim(coalesce(p_row->>'sell_price','')), '')::numeric;
  d date := nullif(p_row->>'bought_on','')::date;
begin
  if nm = '' then raise exception 'Enter the item'; end if;
  if k = '' then k := 'Other'; end if;
  if pr < 0 or coalesce(sp, 0) < 0 then raise exception 'Amounts must be 0 or more'; end if;
  if rid is null then
    insert into poke_sealed(user_id, bought_on, product, ptype, qty, unit_cost, sell_price, status, sold_for, source, remarks, notes)
    values (uid, d, left(nm, 200), left(k, 40), q, pr, sp, case when sp is null then 'holding' else 'sold' end, coalesce(round(sp * q, 2), 0),
            left(btrim(coalesce(p_row->>'source','')), 120), left(coalesce(p_row->>'remarks',''), 1000), left(coalesce(p_row->>'notes',''), 2000))
    returning * into r;
  else
    update poke_sealed set bought_on = d, product = left(nm, 200), ptype = left(k, 40), qty = q, unit_cost = pr, sell_price = sp,
      status = case when sp is null then 'holding' else 'sold' end, sold_for = coalesce(round(sp * q, 2), 0),
      source = left(btrim(coalesce(p_row->>'source','')), 120), remarks = left(coalesce(p_row->>'remarks',''), 1000), notes = left(coalesce(p_row->>'notes',''), 2000)
    where id = rid and user_id = uid returning * into r;
    if r.id is null then raise exception 'Product not found'; end if;
  end if;
  return to_jsonb(r) - 'user_id';
end $$;

-- ---------------------------------------------------------------- v4: language (EN / JP / CN) on every entry
alter table poke_log add column if not exists lang text not null default 'EN';
alter table poke_sealed alter column lang set default 'EN';

create or replace function poke_lang(p text) returns text language sql immutable as
$$ select case upper(coalesce(p, '')) when 'JP' then 'JP' when 'CN' then 'CN' else 'EN' end $$;

create or replace function poke_save_log(p_token text, p_row jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare uid uuid := auth_user(p_token); r poke_log; rid uuid := nullif(p_row->>'id', '')::uuid;
  nm text := btrim(coalesce(p_row->>'item', ''));
  k text := btrim(coalesce(p_row->>'kind', ''));
  q int := greatest(1, coalesce(nullif(p_row->>'qty','')::int, 1));
  pr numeric := coalesce(nullif(p_row->>'price','')::numeric, 0);
  d date := nullif(p_row->>'happened_on','')::date;
  lg text := poke_lang(p_row->>'lang');
begin
  if nm = '' then raise exception 'Enter the set / item'; end if;
  if k = '' then k := 'Other'; end if;
  if pr < 0 then raise exception 'Price must be 0 or more'; end if;
  if rid is null then
    insert into poke_log(user_id, happened_on, kind, item, lang, qty, price, cost, value, sold_for, status, source, remarks, notes)
    values (uid, d, left(k, 40), left(nm, 200), lg, q, pr, round(q * pr, 2), null, 0, 'holding',
            left(btrim(coalesce(p_row->>'source','')), 120), left(coalesce(p_row->>'remarks',''), 1000), left(coalesce(p_row->>'notes',''), 2000))
    returning * into r;
  else
    update poke_log set happened_on = d, kind = left(k, 40), item = left(nm, 200), lang = lg, qty = q, price = pr, cost = round(q * pr, 2),
      source = left(btrim(coalesce(p_row->>'source','')), 120), remarks = left(coalesce(p_row->>'remarks',''), 1000), notes = left(coalesce(p_row->>'notes',''), 2000)
    where id = rid and user_id = uid returning * into r;
    if r.id is null then raise exception 'Entry not found'; end if;
  end if;
  return to_jsonb(r) - 'user_id';
end $$;

create or replace function poke_save_sealed(p_token text, p_row jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare uid uuid := auth_user(p_token); r poke_sealed; rid uuid := nullif(p_row->>'id', '')::uuid;
  nm text := btrim(coalesce(p_row->>'product', ''));
  k text := btrim(coalesce(p_row->>'ptype', ''));
  q int := greatest(1, coalesce(nullif(p_row->>'qty','')::int, 1));
  pr numeric := coalesce(nullif(p_row->>'unit_cost','')::numeric, 0);
  sp numeric := nullif(btrim(coalesce(p_row->>'sell_price','')), '')::numeric;
  d date := nullif(p_row->>'bought_on','')::date;
  lg text := poke_lang(p_row->>'lang');
begin
  if nm = '' then raise exception 'Enter the set / item'; end if;
  if k = '' then k := 'Other'; end if;
  if pr < 0 or coalesce(sp, 0) < 0 then raise exception 'Prices must be 0 or more'; end if;
  if rid is null then
    insert into poke_sealed(user_id, bought_on, product, ptype, lang, qty, unit_cost, sell_price, status, sold_for, source, remarks, notes)
    values (uid, d, left(nm, 200), left(k, 40), lg, q, pr, sp, case when sp is null then 'holding' else 'sold' end, coalesce(round(sp * q, 2), 0),
            left(btrim(coalesce(p_row->>'source','')), 120), left(coalesce(p_row->>'remarks',''), 1000), left(coalesce(p_row->>'notes',''), 2000))
    returning * into r;
  else
    update poke_sealed set bought_on = d, product = left(nm, 200), ptype = left(k, 40), lang = lg, qty = q, unit_cost = pr, sell_price = sp,
      status = case when sp is null then 'holding' else 'sold' end, sold_for = coalesce(round(sp * q, 2), 0),
      source = left(btrim(coalesce(p_row->>'source','')), 120), remarks = left(coalesce(p_row->>'remarks',''), 1000), notes = left(coalesce(p_row->>'notes',''), 2000)
    where id = rid and user_id = uid returning * into r;
    if r.id is null then raise exception 'Product not found'; end if;
  end if;
  return to_jsonb(r) - 'user_id';
end $$;

-- ---------------------------------------------------------------- v5: estimated current price per unit (S$), e.g. from Claude / PriceCharting
alter table poke_sealed add column if not exists est_price numeric(12,2);
alter table poke_sealed add column if not exists est_at timestamptz;

-- p_items: [{"id": "<uuid>", "est_price": 123.45 | null}, ...]. Only touches your own rows. Returns how many rows changed.
create or replace function poke_set_estimates(p_token text, p_items jsonb) returns int
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare uid uuid := auth_user(p_token); cnt int;
begin
  if jsonb_typeof(p_items) <> 'array' then raise exception 'Expected a list of estimates'; end if;
  if jsonb_array_length(p_items) > 1000 then raise exception 'Too many estimates'; end if;
  with x as (
    select (it->>'id')::uuid as id, nullif(btrim(coalesce(it->>'est_price', '')), '')::numeric as est
    from jsonb_array_elements(p_items) it)
  update poke_sealed s set est_price = round(x.est, 2), est_at = now()
  from x where s.id = x.id and s.user_id = uid and (x.est is null or x.est >= 0);
  get diagnostics cnt = row_count;
  return cnt;
end $$;

-- Saving a sealed product can also set the estimate by hand (only when "est_price" is sent).
create or replace function poke_save_sealed(p_token text, p_row jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare uid uuid := auth_user(p_token); r poke_sealed; rid uuid := nullif(p_row->>'id', '')::uuid;
  nm text := btrim(coalesce(p_row->>'product', ''));
  k text := btrim(coalesce(p_row->>'ptype', ''));
  q int := greatest(1, coalesce(nullif(p_row->>'qty','')::int, 1));
  pr numeric := coalesce(nullif(p_row->>'unit_cost','')::numeric, 0);
  sp numeric := nullif(btrim(coalesce(p_row->>'sell_price','')), '')::numeric;
  d date := nullif(p_row->>'bought_on','')::date;
  lg text := poke_lang(p_row->>'lang');
  has_est boolean := p_row ? 'est_price';
  est numeric := round(nullif(btrim(coalesce(p_row->>'est_price','')), '')::numeric, 2);
begin
  if nm = '' then raise exception 'Enter the set / item'; end if;
  if k = '' then k := 'Other'; end if;
  if pr < 0 or coalesce(sp, 0) < 0 or coalesce(est, 0) < 0 then raise exception 'Prices must be 0 or more'; end if;
  if rid is null then
    insert into poke_sealed(user_id, bought_on, product, ptype, lang, qty, unit_cost, sell_price, status, sold_for, source, remarks, notes, est_price, est_at)
    values (uid, d, left(nm, 200), left(k, 40), lg, q, pr, sp, case when sp is null then 'holding' else 'sold' end, coalesce(round(sp * q, 2), 0),
            left(btrim(coalesce(p_row->>'source','')), 120), left(coalesce(p_row->>'remarks',''), 1000), left(coalesce(p_row->>'notes',''), 2000),
            case when has_est then est end, case when has_est and est is not null then now() end)
    returning * into r;
  else
    update poke_sealed set bought_on = d, product = left(nm, 200), ptype = left(k, 40), lang = lg, qty = q, unit_cost = pr, sell_price = sp,
      status = case when sp is null then 'holding' else 'sold' end, sold_for = coalesce(round(sp * q, 2), 0),
      source = left(btrim(coalesce(p_row->>'source','')), 120), remarks = left(coalesce(p_row->>'remarks',''), 1000), notes = left(coalesce(p_row->>'notes',''), 2000),
      est_at = case when has_est and est is distinct from est_price then (case when est is null then null else now() end) else est_at end,
      est_price = case when has_est then est else est_price end
    where id = rid and user_id = uid returning * into r;
    if r.id is null then raise exception 'Product not found'; end if;
  end if;
  return to_jsonb(r) - 'user_id';
end $$;

-- ---------------------------------------------------------------- v6: Singles (cards & slabs you buy, sell, trade or send for grading)
create table if not exists poke_singles (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references app_users(id) on delete cascade,
  happened_on date,
  action text not null default 'buy' check (action in ('buy', 'sell', 'trade', 'grading')),
  card text not null,                          -- what you bought / sold / got in the trade / sent for grading
  gave text not null default '',               -- trades: what you gave away
  set_name text not null default '',
  lang text not null default 'EN',
  grade text not null default '',              -- Raw, PSA 10, ...
  qty int not null default 1 check (qty > 0),
  amount numeric(12,2) not null default 0,     -- total cash for this entry, always 0 or more
  cash_dir text not null default 'out' check (cash_dir in ('out', 'in', 'none')),   -- out = you paid, in = you received
  source text not null default '',             -- bought from / sold to / traded with / graded by
  remarks text not null default '',
  notes text not null default '',
  created_at timestamptz not null default now()
);
create index if not exists poke_singles_user_idx on poke_singles(user_id, happened_on desc);
alter table poke_singles enable row level security;
revoke all on poke_singles from anon, authenticated;

create or replace function poke_save_single(p_token text, p_row jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare uid uuid := auth_user(p_token); r poke_singles; rid uuid := nullif(p_row->>'id', '')::uuid;
  act text := lower(coalesce(p_row->>'action', 'buy'));
  nm text := btrim(coalesce(p_row->>'card', ''));
  q int := greatest(1, coalesce(nullif(p_row->>'qty','')::int, 1));
  amt numeric := round(coalesce(nullif(btrim(coalesce(p_row->>'amount','')), '')::numeric, 0), 2);
  dir text := lower(coalesce(p_row->>'cash_dir', ''));
  d date := nullif(p_row->>'happened_on','')::date;
begin
  if act not in ('buy', 'sell', 'trade', 'grading') then raise exception 'Unknown action'; end if;
  if nm = '' then raise exception 'Enter the card'; end if;
  if amt < 0 then raise exception 'Amount must be 0 or more'; end if;
  dir := case act when 'sell' then 'in' when 'trade' then (case when dir in ('in', 'out') and amt > 0 then dir else 'none' end) else 'out' end;
  if dir = 'none' then amt := 0; end if;
  if rid is null then
    insert into poke_singles(user_id, happened_on, action, card, gave, set_name, lang, grade, qty, amount, cash_dir, source, remarks, notes)
    values (uid, d, act, left(nm, 200), left(btrim(coalesce(p_row->>'gave','')), 300), left(btrim(coalesce(p_row->>'set_name','')), 120),
            poke_lang(p_row->>'lang'), left(btrim(coalesce(p_row->>'grade','')), 40), q, amt, dir,
            left(btrim(coalesce(p_row->>'source','')), 120), left(coalesce(p_row->>'remarks',''), 1000), left(coalesce(p_row->>'notes',''), 2000))
    returning * into r;
  else
    update poke_singles set happened_on = d, action = act, card = left(nm, 200), gave = left(btrim(coalesce(p_row->>'gave','')), 300),
      set_name = left(btrim(coalesce(p_row->>'set_name','')), 120), lang = poke_lang(p_row->>'lang'), grade = left(btrim(coalesce(p_row->>'grade','')), 40),
      qty = q, amount = amt, cash_dir = dir, source = left(btrim(coalesce(p_row->>'source','')), 120),
      remarks = left(coalesce(p_row->>'remarks',''), 1000), notes = left(coalesce(p_row->>'notes',''), 2000)
    where id = rid and user_id = uid returning * into r;
    if r.id is null then raise exception 'Entry not found'; end if;
  end if;
  return to_jsonb(r) - 'user_id';
end $$;

create or replace function poke_delete_single(p_token text, p_id uuid) returns boolean
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare uid uuid := auth_user(p_token);
begin
  delete from poke_singles where id = p_id and user_id = uid;
  return found;
end $$;

create or replace function poke_load(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare uid uuid := auth_user(p_token);
begin
  return jsonb_build_object(
    'log',      coalesce((select jsonb_agg(to_jsonb(l) - 'user_id' order by l.happened_on desc nulls last, l.created_at desc) from poke_log l where l.user_id = uid), '[]'::jsonb),
    'sealed',   coalesce((select jsonb_agg(to_jsonb(s) - 'user_id' order by s.bought_on desc nulls last, s.created_at desc) from poke_sealed s where s.user_id = uid), '[]'::jsonb),
    'singles',  coalesce((select jsonb_agg(to_jsonb(g) - 'user_id' order by g.happened_on desc nulls last, g.created_at desc) from poke_singles g where g.user_id = uid), '[]'::jsonb),
    'holdings', coalesce((select jsonb_agg(to_jsonb(h) - 'user_id' order by h.recorded_at desc) from (select * from poke_holdings where user_id = uid order by recorded_at desc limit 100) h), '[]'::jsonb));
end $$;
