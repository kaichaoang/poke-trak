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

-- upgrade older installs: values became optional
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
    'log',    coalesce((select jsonb_agg(to_jsonb(l) - 'user_id' order by l.happened_on desc, l.created_at desc) from poke_log l where l.user_id = uid), '[]'::jsonb),
    'sealed', coalesce((select jsonb_agg(to_jsonb(s) - 'user_id' order by s.bought_on desc, s.created_at desc) from poke_sealed s where s.user_id = uid), '[]'::jsonb));
end $$;

create or replace function poke_save_log(p_token text, p_row jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare uid uuid := auth_user(p_token); r poke_log; rid uuid := nullif(p_row->>'id', '')::uuid;
  nm text := btrim(coalesce(p_row->>'item', ''));
  v numeric := nullif(btrim(coalesce(p_row->>'value','')), '')::numeric;
begin
  if nm = '' then raise exception 'Enter a name'; end if;
  if coalesce(p_row->>'kind', '') not in ('rip','buy','sell','trade','grade','other') then raise exception 'Pick a type'; end if;
  if coalesce(p_row->>'status', 'holding') not in ('holding','sold','gone') then raise exception 'Bad status'; end if;
  if rid is null then
    insert into poke_log(user_id, happened_on, kind, item, set_name, card_no, grade, qty, cost, value, sold_for, status, source, notes)
    values (uid, coalesce(nullif(p_row->>'happened_on','')::date, current_date), p_row->>'kind', left(nm, 200),
            left(btrim(coalesce(p_row->>'set_name','')), 120), left(btrim(coalesce(p_row->>'card_no','')), 30), left(btrim(coalesce(p_row->>'grade','')), 30),
            greatest(1, coalesce(nullif(p_row->>'qty','')::int, 1)),
            coalesce(nullif(p_row->>'cost','')::numeric, 0), v, coalesce(nullif(p_row->>'sold_for','')::numeric, 0),
            coalesce(nullif(p_row->>'status',''), 'holding'), left(btrim(coalesce(p_row->>'source','')), 120), left(coalesce(p_row->>'notes',''), 2000))
    returning * into r;
  else
    update poke_log set happened_on = coalesce(nullif(p_row->>'happened_on','')::date, happened_on), kind = p_row->>'kind', item = left(nm, 200),
      set_name = left(btrim(coalesce(p_row->>'set_name','')), 120), card_no = left(btrim(coalesce(p_row->>'card_no','')), 30), grade = left(btrim(coalesce(p_row->>'grade','')), 30),
      qty = greatest(1, coalesce(nullif(p_row->>'qty','')::int, 1)),
      cost = coalesce(nullif(p_row->>'cost','')::numeric, 0), value = v, sold_for = coalesce(nullif(p_row->>'sold_for','')::numeric, 0),
      status = coalesce(nullif(p_row->>'status',''), 'holding'), source = left(btrim(coalesce(p_row->>'source','')), 120), notes = left(coalesce(p_row->>'notes',''), 2000)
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

create or replace function poke_save_sealed(p_token text, p_row jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare uid uuid := auth_user(p_token); r poke_sealed; rid uuid := nullif(p_row->>'id', '')::uuid;
  nm text := btrim(coalesce(p_row->>'product', ''));
  v numeric := nullif(btrim(coalesce(p_row->>'unit_value','')), '')::numeric;
begin
  if nm = '' then raise exception 'Enter the product name'; end if;
  if coalesce(p_row->>'status', 'holding') not in ('holding','opened','sold') then raise exception 'Bad status'; end if;
  if rid is null then
    insert into poke_sealed(user_id, bought_on, product, set_name, ptype, lang, qty, unit_cost, unit_value, status, sold_for, source, notes)
    values (uid, coalesce(nullif(p_row->>'bought_on','')::date, current_date), left(nm, 200), left(btrim(coalesce(p_row->>'set_name','')), 120),
            left(coalesce(nullif(p_row->>'ptype',''), 'Other'), 40), left(coalesce(nullif(p_row->>'lang',''), 'EN'), 10),
            greatest(1, coalesce(nullif(p_row->>'qty','')::int, 1)),
            coalesce(nullif(p_row->>'unit_cost','')::numeric, 0), v,
            coalesce(nullif(p_row->>'status',''), 'holding'), coalesce(nullif(p_row->>'sold_for','')::numeric, 0),
            left(btrim(coalesce(p_row->>'source','')), 120), left(coalesce(p_row->>'notes',''), 2000))
    returning * into r;
  else
    update poke_sealed set bought_on = coalesce(nullif(p_row->>'bought_on','')::date, bought_on), product = left(nm, 200),
      set_name = left(btrim(coalesce(p_row->>'set_name','')), 120), ptype = left(coalesce(nullif(p_row->>'ptype',''), 'Other'), 40),
      lang = left(coalesce(nullif(p_row->>'lang',''), 'EN'), 10), qty = greatest(1, coalesce(nullif(p_row->>'qty','')::int, 1)),
      unit_cost = coalesce(nullif(p_row->>'unit_cost','')::numeric, 0), unit_value = v,
      status = coalesce(nullif(p_row->>'status',''), 'holding'), sold_for = coalesce(nullif(p_row->>'sold_for','')::numeric, 0),
      source = left(btrim(coalesce(p_row->>'source','')), 120), notes = left(coalesce(p_row->>'notes',''), 2000)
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
