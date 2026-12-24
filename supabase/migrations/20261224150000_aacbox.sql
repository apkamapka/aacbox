-- Powiadomienia aacbox: pudełka, telefony opiekunów i wezwania (karta leży na pudełku).
--
-- Z tabel i funkcji korzysta wyłącznie funkcja brzegowa "aacbox" (service_role).
-- RLS jest włączone bez żadnych zasad, więc klucz publiczny nic tu nie zobaczy.
-- Wszystkie nazwy zaczynają się od "aacbox_", żeby serwer mógł dzielić projekt z inną aplikacją.

create table public.aacbox_boxes (
  id text primary key check (id ~ '^[0-9a-f]{16}$'),
  key_hash text not null check (key_hash ~ '^[0-9a-f]{64}$'),  -- SHA-256 klucza, sam klucz znają pudełko i telefony
  created_at timestamptz not null default now(),
  seen_at timestamptz  -- ostatnie zgłoszenie pudełka
);

create table public.aacbox_phones (
  box_id text not null references public.aacbox_boxes (id) on delete cascade,
  phone_id text not null check (phone_id ~ '^[0-9a-f]{16}$'),
  token text not null check (char_length(token) between 10 and 4096),  -- adres telefonu w Firebase
  lang text not null default 'pl' check (lang in ('pl', 'en')),
  name text not null default '' check (char_length(name) <= 40),  -- np. "Mama"
  updated_at timestamptz not null default now(),
  primary key (box_id, phone_id)
);

create table public.aacbox_calls (
  box_id text not null references public.aacbox_boxes (id) on delete cascade,
  id text not null check (id ~ '^[0-9a-f]{16}$'),
  card text not null default '' check (char_length(card) <= 24),
  label text not null default '' check (char_length(label) <= 80),
  box_name text not null default '' check (char_length(box_name) <= 40),
  test boolean not null default false,
  pushes integer not null default 0,  -- numer ostatniego powiadomienia
  acks integer not null default 0,    -- ile razy ktoś kliknął „Idę”
  acked_by text not null default '',
  acked_at timestamptz,               -- puste = nikt nie idzie (po przypomnieniu znowu puste)
  started_at timestamptz not null default now(),
  pushed_at timestamptz,
  ended_at timestamptz,               -- karta zdjęta
  primary key (box_id, id)
);

alter table public.aacbox_boxes enable row level security;
alter table public.aacbox_phones enable row level security;
alter table public.aacbox_calls enable row level security;
revoke all on public.aacbox_boxes, public.aacbox_phones, public.aacbox_calls from anon, authenticated;
grant all on public.aacbox_boxes, public.aacbox_phones, public.aacbox_calls to service_role;

-- Sprawdza klucz pudełka: '' = dobry, 'nobox' = nie ma takiego pudełka, 'auth' = zły klucz.
create function public.aacbox_check(p_box text, p_key_hash text)
returns text language sql stable set search_path = '' as $$
  select coalesce(
    (select case when b.key_hash = p_key_hash then '' else 'auth' end
       from public.aacbox_boxes b where b.id = p_box),
    'nobox');
$$;

-- Telefon włącza powiadomienia z pudełka. Pierwszy telefon zakłada też pudełko.
create function public.aacbox_register(
  p_box text, p_key_hash text, p_phone text, p_token text, p_lang text, p_name text)
returns jsonb language plpgsql set search_path = '' as $$
declare
  problem text := public.aacbox_check(p_box, p_key_hash);
begin
  if problem = 'nobox' then
    -- Adres serwera jest jawny, więc zakładanie pudełek ma rozsądny limit.
    if (select count(*) from public.aacbox_boxes where created_at > now() - interval '1 hour') >= 300 then
      return jsonb_build_object('err', 'busy');
    end if;
    insert into public.aacbox_boxes (id, key_hash) values (p_box, p_key_hash) on conflict (id) do nothing;
    problem := public.aacbox_check(p_box, p_key_hash);
  end if;
  if problem <> '' then
    return jsonb_build_object('err', problem);
  end if;
  delete from public.aacbox_phones where box_id = p_box and token = p_token and phone_id <> p_phone;
  insert into public.aacbox_phones as ph (box_id, phone_id, token, lang, name)
    values (p_box, p_phone, p_token, p_lang, p_name)
    on conflict (box_id, phone_id) do update
      set token = excluded.token, lang = excluded.lang, name = excluded.name, updated_at = now();
  -- Najwyżej 10 telefonów na pudełko, najdawniej używane wypadają.
  delete from public.aacbox_phones where box_id = p_box and phone_id in (
    select phone_id from public.aacbox_phones where box_id = p_box order by updated_at desc, phone_id offset 10);
  return jsonb_build_object('phones', (select count(*) from public.aacbox_phones where box_id = p_box));
end $$;

create function public.aacbox_unregister(p_box text, p_key_hash text, p_phone text)
returns jsonb language plpgsql set search_path = '' as $$
declare
  problem text := public.aacbox_check(p_box, p_key_hash);
begin
  if problem <> '' then
    return jsonb_build_object('err', problem);
  end if;
  delete from public.aacbox_phones where box_id = p_box and phone_id = p_phone;
  return '{}';
end $$;

-- Pudełko dostało nowy klucz („Usuń inne telefony”): stare dane znikają.
create function public.aacbox_drop(p_box text, p_key_hash text)
returns jsonb language plpgsql set search_path = '' as $$
declare
  problem text := public.aacbox_check(p_box, p_key_hash);
begin
  if problem <> '' then
    return jsonb_build_object('err', problem);
  end if;
  delete from public.aacbox_boxes where id = p_box;
  return '{}';
end $$;

-- Karta leży: pudełko prosi o powiadomienie numer p_n. p_acks = ile „Idę” już zna.
-- push=false, gdy to powtórka tej samej prośby albo gdy ktoś właśnie kliknął „Idę”.
create function public.aacbox_call(
  p_box text, p_key_hash text, p_call text, p_card text, p_label text, p_name text,
  p_n integer, p_acks integer, p_test boolean)
returns jsonb language plpgsql set search_path = '' as $$
declare
  problem text := public.aacbox_check(p_box, p_key_hash);
  c public.aacbox_calls;
begin
  if problem <> '' then
    return jsonb_build_object('err', problem);
  end if;
  update public.aacbox_boxes set seen_at = now() where id = p_box;
  delete from public.aacbox_calls where box_id = p_box and started_at < now() - interval '2 days' and id <> p_call;
  insert into public.aacbox_calls (box_id, id, card, label, box_name, test)
    values (p_box, p_call, p_card, p_label, p_name, p_test)
    on conflict (box_id, id) do nothing;
  select * into c from public.aacbox_calls where box_id = p_box and id = p_call for update;
  if c.acks > p_acks or p_n <= c.pushes then
    return jsonb_build_object('push', false, 'acks', c.acks, 'by', c.acked_by);
  end if;
  update public.aacbox_calls
    set pushes = p_n, pushed_at = now(), acked_at = null, acked_by = '', ended_at = null,
        label = p_label, box_name = p_name
    where box_id = p_box and id = p_call;
  return jsonb_build_object(
    'push', true, 'acks', c.acks, 'by', '',
    'minutes', floor(extract(epoch from now() - c.started_at) / 60)::integer,
    'started', to_char(c.started_at at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    'phones', (select coalesce(jsonb_agg(jsonb_build_object('token', ph.token, 'lang', ph.lang)), '[]')
                 from public.aacbox_phones ph where ph.box_id = p_box));
end $$;

-- Pudełko pyta, czy ktoś już idzie.
create function public.aacbox_state(p_box text, p_key_hash text, p_call text)
returns jsonb language plpgsql set search_path = '' as $$
declare
  problem text := public.aacbox_check(p_box, p_key_hash);
begin
  if problem <> '' then
    return jsonb_build_object('err', problem);
  end if;
  return coalesce(
    (select jsonb_build_object('acks', acks, 'by', acked_by)
       from public.aacbox_calls where box_id = p_box and id = p_call),
    jsonb_build_object('acks', 0, 'by', ''));
end $$;

-- Karta zdjęta.
create function public.aacbox_end(p_box text, p_key_hash text, p_call text)
returns jsonb language plpgsql set search_path = '' as $$
declare
  problem text := public.aacbox_check(p_box, p_key_hash);
begin
  if problem <> '' then
    return jsonb_build_object('err', problem);
  end if;
  update public.aacbox_calls set ended_at = now() where box_id = p_box and id = p_call and ended_at is null;
  return '{}';
end $$;

-- Opiekun kliknął „Idę”. Pierwsze kliknięcie się liczy, pozostałe telefony dostają cichą wiadomość.
create function public.aacbox_ack(p_box text, p_key_hash text, p_phone text, p_call text)
returns jsonb language plpgsql set search_path = '' as $$
declare
  problem text := public.aacbox_check(p_box, p_key_hash);
  c public.aacbox_calls;
  who text;
begin
  if problem <> '' then
    return jsonb_build_object('err', problem);
  end if;
  select * into c from public.aacbox_calls where box_id = p_box and id = p_call for update;
  if not found then
    return jsonb_build_object('err', 'nocall');
  end if;
  if c.acked_at is not null or c.ended_at is not null then
    return jsonb_build_object('first', false, 'by', c.acked_by, 'ended', c.ended_at is not null);
  end if;
  who := coalesce((select name from public.aacbox_phones where box_id = p_box and phone_id = p_phone), '');
  update public.aacbox_calls set acks = acks + 1, acked_at = now(), acked_by = who
    where box_id = p_box and id = p_call;
  return jsonb_build_object(
    'first', true, 'by', who, 'ended', false, 'label', c.label, 'card', c.card, 'name', c.box_name, 'test', c.test,
    'phones', (select coalesce(jsonb_agg(jsonb_build_object('token', ph.token, 'lang', ph.lang)), '[]')
                 from public.aacbox_phones ph where ph.box_id = p_box and ph.phone_id <> p_phone));
end $$;

-- Wezwania dla aplikacji: trwające albo to jedno wskazane (także zakończone).
create function public.aacbox_calls_for_phone(p_box text, p_key_hash text, p_call text default null)
returns jsonb language plpgsql set search_path = '' as $$
declare
  problem text := public.aacbox_check(p_box, p_key_hash);
begin
  if problem <> '' then
    return jsonb_build_object('err', problem);
  end if;
  return jsonb_build_object('calls', (
    select coalesce(jsonb_agg(jsonb_build_object(
        'call', id, 'card', card, 'label', label, 'name', box_name, 'test', test,
        'acked', acked_at is not null, 'by', acked_by, 'ended', ended_at is not null,
        'seconds', floor(extract(epoch from coalesce(ended_at, now()) - started_at))::integer)
        order by started_at desc), '[]')
      from public.aacbox_calls
      where box_id = p_box
        and (id = p_call or (p_call is null and ended_at is null and not test and pushed_at > now() - interval '3 hours'))));
end $$;

-- Firebase zgłosił, że aplikacji nie ma już na tym telefonie.
create function public.aacbox_forget_token(p_token text)
returns void language sql set search_path = '' as $$
  delete from public.aacbox_phones where token = p_token;
$$;

do $$
declare
  f regprocedure;
begin
  for f in
    select p.oid::regprocedure from pg_catalog.pg_proc p
      join pg_catalog.pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname like 'aacbox\_%'
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $$;
