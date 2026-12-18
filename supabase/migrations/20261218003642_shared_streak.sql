-- Racha compartida con cada amigo (CLAUDE.md, "Racha aprobada (2026-12-18)"): días seguidos en que los dos cuentan
-- (también los recuperados), hasta hoy o, si hoy aún no cuentan los dos, ayer. Automática, sin aceptar nada.

-- Igual que en live_duels, más 'streak' de cada amigo: { days, today (si hoy ya cuentan los dos) }; null en las
-- solicitudes. Todos los amigos en una sola consulta. La compartida nunca es más larga que la racha actual propia, y
-- dentro de ella todos los días cuentan para mí: los días compartidos son los del amigo en ese tramo (un recorrido por
-- rango de la clave primaria por amigo). En ellos, de más reciente a más antiguo, el n-ésimo es de la racha si es
-- `primero - (n - 1)`. current_player_id va entre paréntesis para que se calcule una vez y no en cada fila.
create or replace function public.list_friends()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with mine as (
    select
      case when f.requester_id = (select public.current_player_id()) then f.addressee_id else f.requester_id end as other_id,
      case
        when f.status = 'accepted' then 'friends'
        when f.requester_id = (select public.current_player_id()) then 'outgoing'
        else 'incoming'
      end as bucket
    from public.friendships as f
    where (select public.current_player_id()) in (f.requester_id, f.addressee_id)
  ),
  -- Mi racha actual: del día `since` al `last` (hoy, o ayer si hoy aún no cuenta). Sin racha, since > last.
  my_run as materialized (
    select r.today, r.last, r.last - public.streak_run(r.uid, null, r.last) + 1 as since
    from (
      select u.uid, u.today,
        case when public.streak_counts(u.uid, null, u.today) then u.today else u.today - 1 end as last
      from (select public.current_player_id() as uid, public.daily_today() as today) as u
    ) as r
  ),
  shared as (
    select o.player_id, o.day, r.today,
      row_number() over (partition by o.player_id order by o.day desc) as n,
      max(o.day) over (partition by o.player_id) as first_day
    from my_run as r
    join mine as m on m.bucket = 'friends'
    join public.streak_days as o on o.player_id = m.other_id and o.day between r.since and r.last
  ),
  streaks as (
    select player_id,
      count(*) filter (where day = first_day - (n - 1)::integer) as days,
      bool_or(day = today) as today
    from shared
    where first_day >= today - 1
    group by player_id
  )
  select jsonb_build_object(
    'friends', coalesce(jsonb_agg(entry order by entry ->> 'username') filter (where bucket = 'friends'), '[]'),
    'incoming', coalesce(jsonb_agg(entry order by entry ->> 'username') filter (where bucket = 'incoming'), '[]'),
    'outgoing', coalesce(jsonb_agg(entry order by entry ->> 'username') filter (where bucket = 'outgoing'), '[]')
  )
  from (
    select m.bucket, jsonb_build_object(
      'id', p.id,
      'username', p.username,
      'avatarId', p.avatar_id,
      'xp', p.xp,
      'presence', case
        when m.bucket = 'friends' then public.presence_of((select public.current_player_id()), p.id)
        else 'offline'
      end,
      'streak', case when m.bucket = 'friends' then jsonb_build_object(
        'days', coalesce(s.days, 0),
        'today', coalesce(s.today, false)
      ) end
    ) as entry
    from mine as m
    join public.profiles as p on p.id = m.other_id
    left join streaks as s on s.player_id = m.other_id
  ) as e;
$$;
