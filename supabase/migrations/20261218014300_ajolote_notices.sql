-- Fase 5: avisos push del ajolote, como mucho uno al día por jugador (hora de España): "racha en peligro" a las
-- 20:00, "reto disponible" a las 11:00 y "un amigo te ha superado en el reto" al momento, entre las 9:00 y las 22:00.
-- Solo push (no son filas de notifications); cada tipo se puede apagar (profiles.muted_notices).

-- El último aviso del ajolote de cada jugador: basta para el máximo de uno al día y no crece.
create table public.ajolote_notices (
  player_id uuid primary key references auth.users (id) on delete cascade,
  day date not null,
  kind text not null check (kind in ('daily_available', 'streak_danger', 'friend_beat'))
);

alter table public.ajolote_notices enable row level security;
revoke all on public.ajolote_notices from anon, authenticated;

-- Envía el aviso si ese día aún no le ha llegado otro. Devuelve si lo ha enviado.
create function public.send_ajolote_notice(player uuid, notice_day date, notice_kind text, extra jsonb default '{}')
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.ajolote_notices as n (player_id, day, kind) values (player, notice_day, notice_kind)
  on conflict (player_id) do update set day = excluded.day, kind = excluded.kind where n.day < excluded.day;
  if not found then
    return false;
  end if;
  perform public.push_to(player, extra || jsonb_build_object('kind', notice_kind));
  return true;
end;
$$;

-- Recordatorios del reto y de la racha. pg_cron la llama cada 15 min; `at` permite probarla a cualquier hora.
-- Racha en peligro (20:00-22:59): contó ayer y hoy aún no. Reto disponible (11:00-19:59): sin racha (ayer no contó),
-- hoy tampoco y ha jugado algo en los últimos 7 días. Solo a quien tiene algún dispositivo suscrito.
create function public.send_daily_reminders(at timestamptz default now())
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  local_time timestamp := at at time zone 'Europe/Madrid';
  today date := local_time::date;
  notice_kind text := case
    when extract(hour from local_time) between 11 and 19 then 'daily_available'
    when extract(hour from local_time) between 20 and 22 then 'streak_danger'
  end;
  player uuid;
  total integer := 0;
begin
  if notice_kind is null then
    return 0;
  end if;
  for player in
    select s.user_id
    from (select distinct user_id from public.push_subscriptions) as s
    join public.profiles as p on p.id = s.user_id
    where not (case notice_kind when 'streak_danger' then 'streak' else 'daily' end = any(p.muted_notices))
      and not public.streak_counts(s.user_id, null, today)
      and not exists (select 1 from public.ajolote_notices as n where n.player_id = s.user_id and n.day = today)
      and case notice_kind
        when 'streak_danger' then public.streak_counts(s.user_id, null, today - 1)
        else not public.streak_counts(s.user_id, null, today - 1)
          and exists (
            select 1 from public.served_questions as q
            where q.player_id = s.user_id and q.served_at > at - interval '7 days'
          )
      end
  loop
    if public.send_ajolote_notice(player, today, notice_kind, case notice_kind
      when 'streak_danger' then jsonb_build_object('days', public.streak_run(player, null, today - 1))
      else '{}'::jsonb
    end) then
      total := total + 1;
    end if;
  end loop;
  return total;
end;
$$;

select cron.schedule('send-daily-reminders', '*/15 * * * *', 'select public.send_daily_reminders()');

-- Al terminar el reto de hoy (no uno recuperado) entre las 9:00 y las 22:00: a cada amigo que ya lo terminó con menos
-- puntos le llega "{name} te ha superado". Devuelve cuántos avisos ha enviado; `at` permite probarla a cualquier hora.
create function public.send_friend_beat(m public.quick_matches, at timestamptz default now())
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  local_time timestamp := at at time zone 'Europe/Madrid';
  today date := local_time::date;
  score integer := (select coalesce(sum(points), 0) from public.quick_match_rounds where match_id = m.id);
  actor text := (select username from public.profiles where id = m.owner_id);
  friend uuid;
  total integer := 0;
begin
  if m.daily_day is distinct from today or m.recovered_at is not null
     or extract(hour from local_time) not between 9 and 21 then
    return 0;
  end if;
  for friend in
    select fm.owner_id
    from public.friendships as f
    join public.quick_matches as fm
      on fm.daily_day = today and fm.finished_at is not null and fm.recovered_at is null
      and fm.owner_id = case when f.requester_id = m.owner_id then f.addressee_id else f.requester_id end
    join public.profiles as p on p.id = fm.owner_id
    where f.status = 'accepted' and m.owner_id in (f.requester_id, f.addressee_id)
      and not ('friends' = any(p.muted_notices))
      and exists (select 1 from public.push_subscriptions where user_id = fm.owner_id)
      and (select coalesce(sum(points), 0) from public.quick_match_rounds where match_id = fm.id) < score
  loop
    if public.send_ajolote_notice(friend, today, 'friend_beat', jsonb_build_object('actorName', actor)) then
      total := total + 1;
    end if;
  end loop;
  return total;
end;
$$;

create function public.daily_friend_beat()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.send_friend_beat(new);
  return new;
end;
$$;

create trigger quick_matches_friend_beat
  after update of finished_at on public.quick_matches
  for each row
  when (old.finished_at is null and new.finished_at is not null and new.daily_day is not null)
  execute function public.daily_friend_beat();

revoke execute on function public.send_ajolote_notice(uuid, date, text, jsonb) from public, anon, authenticated;
revoke execute on function public.send_daily_reminders(timestamptz) from public, anon, authenticated;
revoke execute on function public.send_friend_beat(public.quick_matches, timestamptz) from public, anon, authenticated;
revoke execute on function public.daily_friend_beat() from public, anon, authenticated;
