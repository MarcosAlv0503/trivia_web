-- "Mejor que el X % de hoy" al terminar el reto diario: get_daily añade `betterThan` a la partida terminada del
-- jugador. X = % de quienes ya lo han terminado hoy (contándole a él) con menos puntos (estricto), redondeado hacia
-- abajo; null si lo han terminado menos de 10 o si X < 1. Resto igual que en daily_challenge.
create or replace function public.get_daily()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := public.current_player_id();
  viewer_locale text := (select locale from public.profiles where id = uid);
  ch public.daily_challenges := public.ensure_daily_challenge();
  m public.quick_matches;
  mine jsonb;
  finishers integer;
  below integer;
begin
  select * into m from public.quick_matches where daily_day = ch.day and owner_id = uid;
  if m.id is not null then
    mine := public.daily_result(m, viewer_locale) || jsonb_build_object(
      'id', m.id,
      'finished', m.finished_at is not null,
      'xp', public.xp_gain(uid, m.id, null)
    );
  end if;

  if m.finished_at is not null then
    -- shortcut: suma en cada consulta las respuestas de todos los que lo han terminado hoy; vale para miles de
    -- jugadores al día, guardar la puntuación en quick_matches si crece mucho.
    select count(*), count(*) filter (where s.score < (mine ->> 'score')::integer)
    into finishers, below
    from (
      select sum(r.points) as score
      from public.quick_matches as fm
      join public.quick_match_rounds as r on r.match_id = fm.id
      where fm.daily_day = ch.day and fm.finished_at is not null
      group by fm.id
    ) as s;
    mine := mine || jsonb_build_object('betterThan', case
      when finishers >= 10 and 100 * below / finishers >= 1 then 100 * below / finishers
    end);
  end if;

  return jsonb_build_object(
    'number', ch.number,
    'match', mine,
    'friends', case when m.finished_at is null then '[]'::jsonb else (
      select coalesce(jsonb_agg(entry order by (entry ->> 'score')::integer desc, entry ->> 'username'), '[]'::jsonb)
      from (
        select public.daily_result(fm, viewer_locale) || jsonb_build_object(
          'id', p.id, 'username', p.username, 'avatarId', p.avatar_id, 'xp', p.xp
        ) as entry
        from public.friendships as f
        join public.quick_matches as fm
          on fm.daily_day = ch.day and fm.finished_at is not null
          and fm.owner_id = case when f.requester_id = uid then f.addressee_id else f.requester_id end
        join public.profiles as p on p.id = fm.owner_id
        where f.status = 'accepted' and uid in (f.requester_id, f.addressee_id)
      ) as e
    ) end
  );
end;
$$;
