-- Tiempo ampliado (accesibilidad): 30 s por pregunta en vez de 15, solo en la rápida en solitario y local. Cada
-- partida guarda su tiempo por pregunta; las existentes y los retos quedan en 15 s (valor por defecto). Los umbrales
-- de bonificación no cambian: +5 en menos de 3 s y +2 en menos de 7,5 s, también con 30 s. El margen de latencia
-- sigue en 2 s. El duelo, el relámpago y el reto no cambian.

alter table public.quick_matches
  add column time_limit_ms integer not null default 15000,
  add constraint quick_matches_time_limit_check
    check (time_limit_ms in (15000, 30000) and (daily_day is null or time_limit_ms = 15000));

-- Nuevo argumento: se borra la versión de dos argumentos para que no queden dos funciones con el mismo nombre.
-- Resto igual que en served_questions.
drop function public.start_quick_match(text, uuid[]);

create function public.start_quick_match(
  match_difficulty text,
  guest_ids uuid[] default '{}',
  extended_time boolean default false
)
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

  insert into public.quick_matches (owner_id, locale, difficulty, player_count, time_limit_ms)
  values (uid, host.locale, match_difficulty, player_total,
    case when coalesce(extended_time, false) then 30000 else 15000 end)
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

revoke execute on function public.start_quick_match(text, uuid[], boolean) from public, anon;
grant execute on function public.start_quick_match(text, uuid[], boolean) to authenticated;

-- Más 'timeLimitMs' (la revancha conserva el tiempo de la partida). Resto igual que en xp_and_levels.
create or replace function public.get_quick_match(match_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', m.id,
    'difficulty', m.difficulty,
    'timeLimitMs', m.time_limit_ms,
    'total', m.player_count * 7,
    'nextPosition', (
      select min(r.position) from public.quick_match_rounds as r
      where r.match_id = m.id and r.answered_at is null
    ),
    'players', (
      select jsonb_agg(jsonb_build_object(
        'seat', p.seat,
        'name', p.name,
        'avatarId', p.avatar_id,
        'score', coalesce(s.score, 0),
        'correct', coalesce(s.correct, 0)
      ) order by p.seat)
      from public.quick_match_players as p
      left join lateral (
        select sum(r.points)::integer as score, count(*) filter (where r.is_correct)::integer as correct
        from public.quick_match_rounds as r
        where r.match_id = m.id and r.position % m.player_count = p.seat
      ) as s on true
      where p.match_id = m.id
    ),
    'xp', public.xp_gain(m.owner_id, m.id, null)
  )
  from public.quick_matches as m
  where m.id = get_quick_match.match_id and m.owner_id = (select auth.uid());
$$;

-- 'timeLimitMs' de la partida (antes 15000 fijo). Resto igual que en daily_challenge.
create or replace function public.serve_quick_question(match_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  m public.quick_matches;
  r public.quick_match_rounds;
begin
  select * into m from public.quick_matches
  where id = serve_quick_question.match_id and owner_id = (select auth.uid());
  if not found then
    raise exception 'partida no encontrada' using errcode = 'no_data_found';
  end if;
  if m.daily_day <> public.daily_today() then
    raise exception 'reto caducado' using errcode = 'P0001', hint = 'daily_expired';
  end if;

  select * into r from public.quick_match_rounds
  where quick_match_rounds.match_id = m.id and answered_at is null
  order by position
  limit 1
  for update;
  if not found then
    raise exception 'partida terminada' using errcode = 'P0001', hint = 'match_finished';
  end if;

  if r.served_at is null then
    update public.quick_match_rounds set served_at = clock_timestamp()
    where quick_match_rounds.match_id = r.match_id and position = r.position
    returning * into r;
  end if;

  return (
    select jsonb_build_object(
      'position', r.position,
      'seat', r.position % m.player_count,
      'timeLimitMs', m.time_limit_ms,
      'elapsedMs', floor(extract(epoch from clock_timestamp() - r.served_at) * 1000)::integer,
      'category', jsonb_build_object('id', c.id, 'name', ct.name, 'color', c.color),
      'topical', q.topical,
      'prompt', t.prompt,
      'answers', (
        select jsonb_agg(t.answers[o.idx] order by o.ord)
        from unnest(r.answer_order) with ordinality as o (idx, ord)
      )
    )
    from public.questions as q
    join public.question_translations as t on t.question_id = q.id and t.locale = m.locale
    join public.categories as c on c.id = q.category_id
    join public.category_translations as ct on ct.category_id = c.id and ct.locale = m.locale
    where q.id = r.question_id
  );
end;
$$;

-- Plazo con el tiempo de la partida; bonificación con los umbrales de siempre. Resto igual que en question_stats.
create or replace function public.answer_quick_question(match_id uuid, question_position integer, choice integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  -- answer_points da +2 por debajo de la mitad de este tiempo: con 15000 el umbral es 7,5 s aunque la partida
  -- tenga tiempo ampliado.
  bonus_base_ms constant integer := 15000;
  -- Margen para la latencia de red: una respuesta que llega algo tarde aún cuenta (sin bonus).
  grace_ms constant integer := 2000;
  m public.quick_matches;
  r public.quick_match_rounds;
  elapsed_ms integer;
  correct_choice integer;
  hit boolean;
  earned integer;
  finished boolean;
begin
  select * into m from public.quick_matches
  where id = answer_quick_question.match_id and owner_id = (select auth.uid());
  if not found then
    raise exception 'partida no encontrada' using errcode = 'no_data_found';
  end if;

  select * into r from public.quick_match_rounds
  where quick_match_rounds.match_id = m.id and position = question_position
  for update;
  if not found or r.served_at is null or r.answered_at is not null then
    raise exception 'pregunta no disponible' using errcode = 'P0001', hint = 'question_unavailable';
  end if;
  if choice is not null and (choice < 0 or choice >= cardinality(r.answer_order)) then
    raise exception 'respuesta no válida' using errcode = 'check_violation';
  end if;

  elapsed_ms := floor(extract(epoch from clock_timestamp() - r.served_at) * 1000)::integer;
  correct_choice := array_position(r.answer_order, 1::smallint) - 1;
  hit := choice is not distinct from correct_choice and elapsed_ms <= m.time_limit_ms + grace_ms;
  earned := public.answer_points(hit, elapsed_ms, bonus_base_ms);

  update public.quick_match_rounds
  set answered_at = clock_timestamp(), chosen = choice, is_correct = hit, points = earned
  where quick_match_rounds.match_id = m.id and position = r.position;

  finished := not exists (
    select 1 from public.quick_match_rounds
    where quick_match_rounds.match_id = m.id and answered_at is null
  );
  if finished then
    update public.quick_matches set finished_at = now() where id = m.id;
  end if;

  return jsonb_build_object(
    'correctIndex', correct_choice,
    'isCorrect', hit,
    'points', earned,
    'finished', finished,
    'hitRate', public.question_hit_rate(r.question_id)
  );
end;
$$;
