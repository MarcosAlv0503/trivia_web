-- Fase 5, tarea 6: racha diaria (reglas en CLAUDE.md, "Racha aprobada (2026-12-18)"). Un día cuenta si el jugador
-- termina el reto diario de ese día, también el que se cierra solo al dejarlo a medias. Día de España, como el reto.
-- Los días que cuentan se guardan en streak_days; la racha actual y la mejor se calculan al vuelo.

create table public.streak_days (
  player_id uuid not null references auth.users (id) on delete cascade,
  day date not null,
  primary key (player_id, day)
);

alter table public.streak_days enable row level security;
revoke all on public.streak_days from anon, authenticated;

-- Al terminar una partida del reto, su día cuenta.
create function public.daily_streak_day()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.streak_days (player_id, day) values (new.owner_id, new.daily_day) on conflict do nothing;
  return null;
end;
$$;

create trigger quick_matches_streak_day
  after update of finished_at on public.quick_matches
  for each row
  when (old.finished_at is null and new.finished_at is not null and new.daily_day is not null)
  execute function public.daily_streak_day();

-- Historial: los retos ya terminados también cuentan. Solo añade filas.
insert into public.streak_days (player_id, day)
select owner_id, daily_day from public.quick_matches
where daily_day is not null and finished_at is not null
on conflict do nothing;

-- Si el día cuenta para a y, si se da b, también para b.
create function public.streak_counts(a uuid, b uuid, d date)
returns boolean
language sql
stable
set search_path = ''
as $$
  select exists (select 1 from public.streak_days as s where s.player_id = a and s.day = d)
    and (b is null or exists (select 1 from public.streak_days as s where s.player_id = b and s.day = d));
$$;

-- Racha actual: días seguidos que cuentan para a (y para b: racha compartida) acabando hoy o, si hoy aún no cuenta,
-- ayer (sigue viva hasta las 00:00). Recorre hacia atrás día a día por la clave primaria: cuesta lo que la racha.
create function public.streak_current(a uuid, b uuid default null)
returns integer
language sql
stable
set search_path = ''
as $$
  with recursive run (day) as (
    select s.day from (
      select v.day from (values (public.daily_today()), (public.daily_today() - 1)) as v (day)
      where public.streak_counts(a, b, v.day)
      order by v.day desc
      limit 1
    ) as s
    union all
    select run.day - 1 from run where public.streak_counts(a, b, run.day - 1)
  )
  select count(*)::integer from run;
$$;

-- Mejor racha: la isla de días seguidos más larga del historial.
create function public.streak_best(player uuid)
returns integer
language sql
stable
set search_path = ''
as $$
  select coalesce(max(n), 0)::integer from (
    select count(*) as n
    from (
      select s.day - (row_number() over (order by s.day))::integer as island
      from public.streak_days as s
      where s.player_id = player
    ) as d
    group by d.island
  ) as islands;
$$;

revoke execute on function public.daily_streak_day() from public, anon, authenticated;
revoke execute on function public.streak_counts(uuid, uuid, date) from public, anon, authenticated;
revoke execute on function public.streak_current(uuid, uuid) from public, anon, authenticated;
revoke execute on function public.streak_best(uuid) from public, anon, authenticated;
