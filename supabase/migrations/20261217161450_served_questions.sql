-- Ningún modo repite preguntas ya vistas en otro. Un solo historial de lo **servido** a cada cuenta en cualquier modo
-- (rápida y reto con todas las rondas de sus partidas, también los turnos de invitados que vio en su dispositivo;
-- duelo por turnos; relámpago). Lo asignado y aún sin servir no cuenta. Lo usan start_quick_match, spin_duel_round
-- (historial de los dos jugadores) e invite_live_duel (de los dos). El reto diario sigue eligiendo igual para todos,
-- pero cuenta como visto. Cada rama filtra por jugador con un índice que ya existe: quick_matches_owner_idx,
-- duel_plays_player_idx y live_duel_answers_player_idx.
create view public.served_questions with (security_invoker = true) as
  select m.owner_id as player_id, r.question_id, r.served_at
  from public.quick_match_rounds as r
  join public.quick_matches as m on m.id = r.match_id
  where r.served_at is not null
  union all
  select p.player_id, p.question_id, p.served_at
  from public.duel_plays as p
  where p.served_at is not null
  union all
  select a.player_id, lq.question_id, a.served_at
  from public.live_duel_answers as a
  join public.live_duel_questions as lq on lq.duel_id = a.duel_id and lq.position = a.position;

revoke all on public.served_questions from public, anon, authenticated;

-- Rápida: el historial de la cuenta en todos los modos (antes solo rápidas y retos). Resto igual que en
-- question_pipeline.
create or replace function public.start_quick_match(match_difficulty text, guest_ids uuid[] default '{}')
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
  host public.profiles;
  new_match_id uuid;
  player_total integer;
  question_total integer;
  assigned integer;
begin
  if uid is null then
    raise exception 'no autenticado' using errcode = 'insufficient_privilege';
  end if;
  select * into host from public.profiles where id = uid;
  if not found then
    raise exception 'perfil no creado' using errcode = 'insufficient_privilege';
  end if;

  guest_ids := coalesce(guest_ids, '{}');
  if cardinality(guest_ids) > 5
     or (select count(distinct g) from unnest(guest_ids) as g) <> cardinality(guest_ids)
     or (select count(*) from public.guests where owner_id = uid and id = any (guest_ids))
        <> cardinality(guest_ids) then
    raise exception 'invitados no válidos' using errcode = 'check_violation';
  end if;

  player_total := 1 + cardinality(guest_ids);
  question_total := player_total * 7;

  insert into public.quick_matches (owner_id, locale, difficulty, player_count)
  values (uid, host.locale, match_difficulty, player_total)
  returning id into new_match_id;

  insert into public.quick_match_players (match_id, seat, name, avatar_id)
  select new_match_id, 0, host.username, host.avatar_id
  union all
  select new_match_id, g.seat, gu.name, gu.avatar_id
  from unnest(guest_ids) with ordinality as g (id, seat)
  join public.guests as gu on gu.id = g.id;

  -- shortcut: ordena todas las preguntas aprobadas de esa dificultad e idioma y recorre todo el historial
  -- de la cuenta; basta para decenas de miles de preguntas y partidas, muestrear o limitar el historial si crece mucho.
  insert into public.quick_match_rounds (match_id, position, question_id, answer_order)
  select new_match_id, (row_number() over () - 1)::smallint, picked.id,
    (select array_agg(i::smallint order by random()) from generate_series(1, picked.answer_count) as i)
  from (
    select q.id, cardinality(t.answers) as answer_count
    from public.questions as q
    join public.question_translations as t on t.question_id = q.id and t.locale = host.locale
    join public.categories as c on c.id = q.category_id and c.is_active
    join public.category_translations as ct on ct.category_id = c.id and ct.locale = host.locale
    left join (
      select s.question_id, max(s.served_at) as last_seen
      from public.served_questions as s
      where s.player_id = uid
      group by s.question_id
    ) as seen on seen.question_id = q.id
    where public.is_playable(q) and q.difficulty = match_difficulty
    order by seen.last_seen nulls first, random()
    limit question_total
  ) as picked;

  get diagnostics assigned = row_count;
  if assigned < question_total then
    raise exception 'no hay suficientes preguntas' using errcode = 'P0001', hint = 'not_enough_questions';
  end if;

  return new_match_id;
end;
$$;

-- Duelo por turnos: la categoría sigue saliendo al azar; dentro de ella, primero las preguntas que no ha visto
-- ninguno de los dos y luego las vistas hace más tiempo (antes, al azar). Resto igual que en friends_and_duels.
create or replace function public.spin_duel_round(duel_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := public.current_player_id();
  d public.duels := public.lock_active_duel(spin_duel_round.duel_id, uid);
  locale_c text := (select locale from public.profiles where id = d.challenger_id);
  locale_o text := (select locale from public.profiles where id = d.opponent_id);
  chosen_category text;
  new_round smallint;
begin
  if public.duel_next_action(d, uid) <> 'spin' then
    raise exception 'no te toca girar' using errcode = 'P0001', hint = 'not_your_action';
  end if;

  -- Categoría al azar (puede repetirse) entre las que aún tienen al menos 3 preguntas disponibles.
  select category_id into chosen_category
  from public.duel_candidates(d, locale_c, locale_o)
  group by category_id
  having count(*) >= 3
  order by random()
  limit 1;
  if chosen_category is null then
    raise exception 'no hay suficientes preguntas' using errcode = 'P0001', hint = 'not_enough_questions';
  end if;

  new_round := d.turn_number;
  insert into public.duel_rounds (duel_id, round, category_id) values (d.id, new_round, chosen_category);

  insert into public.duel_plays (duel_id, round, slot, player_id, question_id, locale, answer_order)
  select d.id, new_round, picked.slot, pl.player_id, picked.question_id, pl.locale,
    (
      select array_agg(i::smallint order by random())
      from generate_series(1, (
        select cardinality(t.answers) from public.question_translations as t
        where t.question_id = picked.question_id and t.locale = pl.locale
      )) as i
    )
  from (
    select c.question_id, (row_number() over ())::smallint as slot
    from (
      select dc.question_id
      from public.duel_candidates(d, locale_c, locale_o) as dc
      left join (
        select s.question_id, max(s.served_at) as last_seen
        from public.served_questions as s
        where s.player_id in (d.challenger_id, d.opponent_id)
        group by s.question_id
      ) as seen on seen.question_id = dc.question_id
      where dc.category_id = chosen_category
      order by seen.last_seen nulls first, random()
      limit 3
    ) as c
  ) as picked
  cross join (values (d.challenger_id, locale_c), (d.opponent_id, locale_o)) as pl (player_id, locale);

  return jsonb_build_object('round', new_round, 'categoryId', chosen_category);
end;
$$;

-- Relámpago: lo visto por cualquiera de los dos en cualquier modo (antes, solo en el relámpago). Resto igual que en
-- live_duels.
create or replace function public.invite_live_duel(friend uuid, match_difficulty text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  pool_size constant integer := 60;
  min_questions constant integer := 20;
  uid uuid := public.current_player_id();
  me public.profiles;
  rival public.profiles;
  new_id uuid;
  assigned integer;
begin
  if friend = uid or not public.are_friends(uid, friend) then
    raise exception 'no sois amigos' using errcode = 'P0001', hint = 'not_friends';
  end if;
  -- Dos invitaciones cruzadas a la vez no pueden dejar a nadie en dos partidas.
  perform pg_advisory_xact_lock(hashtextextended('live:' || x::text, 0))
  from (select unnest(array[uid, friend]) as x order by 1) as locked;
  perform public.settle_live_duels(uid);
  perform public.settle_live_duels(friend);

  if public.live_busy(uid) then
    raise exception 'ya tienes un duelo relámpago' using errcode = 'P0001', hint = 'live_in_progress';
  end if;
  case public.presence_of(uid, friend)
    when 'offline' then
      raise exception 'no está conectado' using errcode = 'P0001', hint = 'friend_offline';
    when 'busy' then
      raise exception 'está jugando' using errcode = 'P0001', hint = 'friend_busy';
    else
      if public.live_busy(friend) then
        raise exception 'está jugando' using errcode = 'P0001', hint = 'friend_busy';
      end if;
  end case;

  select * into me from public.profiles where id = uid;
  select * into rival from public.profiles where id = friend;
  insert into public.live_duels (challenger_id, opponent_id, difficulty, challenger_locale, opponent_locale)
  values (uid, friend, match_difficulty, me.locale, rival.locale)
  returning id into new_id;

  -- Primero las que ninguno de los dos ha visto en ningún modo; después las más antiguas.
  -- shortcut: ordena todas las candidatas; basta para decenas de miles de preguntas, muestrear si crece mucho.
  insert into public.live_duel_questions (duel_id, position, question_id, answer_order)
  select new_id, (row_number() over () - 1)::smallint, picked.id,
    (select array_agg(i::smallint order by random()) from generate_series(1, picked.answer_count) as i)
  from (
    select q.id, least(cardinality(ta.answers), cardinality(tb.answers)) as answer_count
    from public.questions as q
    join public.categories as c on c.id = q.category_id and c.is_active
    join public.question_translations as ta on ta.question_id = q.id and ta.locale = me.locale
    join public.question_translations as tb on tb.question_id = q.id and tb.locale = rival.locale
    left join (
      select s.question_id, max(s.served_at) as last_seen
      from public.served_questions as s
      where s.player_id in (uid, friend)
      group by s.question_id
    ) as seen on seen.question_id = q.id
    where public.is_playable(q) and q.difficulty = match_difficulty
      and exists (select 1 from public.category_translations as ct where ct.category_id = c.id and ct.locale = me.locale)
      and exists (select 1 from public.category_translations as ct where ct.category_id = c.id and ct.locale = rival.locale)
    order by seen.last_seen nulls first, random()
    limit pool_size
  ) as picked;

  get diagnostics assigned = row_count;
  if assigned < min_questions then
    raise exception 'no hay suficientes preguntas' using errcode = 'P0001', hint = 'not_enough_questions';
  end if;
  update public.live_duels set question_count = assigned where id = new_id;

  perform public.notify(friend, 'live_invite', uid, new_id);
  return new_id;
end;
$$;
