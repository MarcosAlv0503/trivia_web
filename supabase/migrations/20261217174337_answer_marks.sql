-- Cajas con el resultado de cada pregunta junto a los puntos (aprobado el 2026-12-17): acierto, fallo, sin responder
-- (tiempo agotado o dada por fallada al salir) o pendiente (null). Rápida: las 7 de cada jugador. Duelo por turnos:
-- las 3 de cada ronda de cada jugador. Relámpago: las 5 últimas de cada jugador; van en la fila de live_duels para que
-- el rival las reciba en vivo por Realtime (lo que ya se ha respondido no es secreto).

-- 'hit', 'miss', 'none' o null (aún sin responder). Espejo de markOf en apps/web/src/components/result-boxes.tsx.
create function public.answer_mark(answered_at timestamptz, chosen smallint, is_correct boolean)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when answered_at is null then null
    when is_correct then 'hit'
    when chosen is null then 'none'
    else 'miss'
  end;
$$;

revoke execute on function public.answer_mark(timestamptz, smallint, boolean) from public, anon, authenticated;

-- Rápida: 'results' de cada jugador, sus preguntas en orden. Resto igual que en quick_extended_time.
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
        'correct', coalesce(s.correct, 0),
        'results', s.results
      ) order by p.seat)
      from public.quick_match_players as p
      left join lateral (
        select sum(r.points)::integer as score, count(*) filter (where r.is_correct)::integer as correct,
          jsonb_agg(public.answer_mark(r.answered_at, r.chosen, r.is_correct) order by r.position) as results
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

-- Duelo por turnos: 'myResults' y 'opponentResults' en cada ronda (por slot). Resto igual que en xp_and_levels.
create or replace function public.get_duel(duel_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
-- En las subconsultas, duel_id es siempre la columna (el parámetro se usa como get_duel.duel_id).
#variable_conflict use_column
declare
  uid uuid := public.current_player_id();
  my_locale text := (select locale from public.profiles where id = uid);
  d public.duels;
  other uuid;
begin
  perform public.expire_duels(uid);
  select * into d from public.duels where id = get_duel.duel_id and uid in (challenger_id, opponent_id);
  if not found then
    return null;
  end if;
  other := case when uid = d.challenger_id then d.opponent_id else d.challenger_id end;

  return jsonb_build_object(
    'id', d.id,
    'difficulty', d.difficulty,
    'roundCount', d.round_count,
    'status', d.status,
    'endReason', d.end_reason,
    'result', public.duel_result(d, uid),
    'turnNumber', d.turn_number,
    'deadline', d.turn_deadline,
    'nextAction', public.duel_next_action(d, uid),
    'canDecline', public.can_decline_duel(d, uid),
    'xpGain', public.xp_gain(uid, null, d.id),
    'me', (
      select jsonb_build_object('id', p.id, 'username', p.username, 'avatarId', p.avatar_id, 'xp', p.xp, 'score',
        (select coalesce(sum(points), 0) from public.duel_plays where duel_id = d.id and player_id = uid))
      from public.profiles as p where p.id = uid
    ),
    'opponent', (
      select jsonb_build_object('id', p.id, 'username', p.username, 'avatarId', p.avatar_id, 'xp', p.xp, 'score',
        (select coalesce(sum(points), 0) from public.duel_plays where duel_id = d.id and player_id = other))
      from public.profiles as p where p.id = other
    ),
    'rounds', coalesce((
      select jsonb_agg(jsonb_build_object(
        'round', r.round,
        'category', jsonb_build_object('id', c.id, 'name', coalesce(ct.name, c.id), 'color', c.color),
        'myPoints', (
          select sum(points) from public.duel_plays
          where duel_id = d.id and round = r.round and player_id = uid and answered_at is not null
        ),
        'opponentPoints', (
          select sum(points) from public.duel_plays
          where duel_id = d.id and round = r.round and player_id = other and answered_at is not null
        ),
        'myResults', (
          select jsonb_agg(public.answer_mark(answered_at, chosen, is_correct) order by slot)
          from public.duel_plays where duel_id = d.id and round = r.round and player_id = uid
        ),
        'opponentResults', (
          select jsonb_agg(public.answer_mark(answered_at, chosen, is_correct) order by slot)
          from public.duel_plays where duel_id = d.id and round = r.round and player_id = other
        )
      ) order by r.round)
      from public.duel_rounds as r
      join public.categories as c on c.id = r.category_id
      left join public.category_translations as ct on ct.category_id = c.id and ct.locale = my_locale
      where r.duel_id = d.id
    ), '[]'::jsonb),
    -- Segmentos de la ruleta.
    'categories', (
      select jsonb_agg(jsonb_build_object('id', c.id, 'name', coalesce(ct.name, c.id), 'color', c.color)
        order by c.sort_order)
      from public.categories as c
      left join public.category_translations as ct on ct.category_id = c.id and ct.locale = my_locale
      where c.is_active
    )
  );
end;
$$;

-- Relámpago: las 5 últimas de cada jugador, de la más antigua a la más reciente. Las partidas ya jugadas se quedan
-- sin ellas (valor por defecto).
alter table public.live_duels
  add column challenger_recent text[] not null default '{}',
  add column opponent_recent text[] not null default '{}';

-- Más 'recent'. Resto igual que en live_duels.
create or replace function public.live_player_summary(d public.live_duels, player uuid, score integer)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', p.id,
    'username', p.username,
    'avatarId', p.avatar_id,
    'xp', p.xp,
    'score', score,
    'answered', (select count(*) from public.live_duel_answers as a
                 where a.duel_id = d.id and a.player_id = player and a.answered_at is not null),
    'correct', (select count(*) from public.live_duel_answers as a
                where a.duel_id = d.id and a.player_id = player and a.is_correct),
    'recent', to_jsonb(case when player = d.challenger_id then d.challenger_recent else d.opponent_recent end)
  )
  from public.profiles as p
  where p.id = player;
$$;

-- Guarda también la caja de la respuesta (y actualiza la fila siempre, no solo al puntuar, para que el rival vea
-- también los fallos). Resto igual que en live_duels.
create or replace function public.answer_live_question(duel_id uuid, question_position integer, choice integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  -- Margen para la latencia de red: una respuesta que llega algo tarde aún cuenta (sin bonus).
  grace_ms constant integer := 1000;
  -- Cajas que se guardan por jugador (LIVE.recentMarks en game-core).
  recent_size constant integer := 5;
  uid uuid := public.current_player_id();
  d public.live_duels;
  a public.live_duel_answers;
  shown_order smallint[];
  answered_ts timestamptz := clock_timestamp();
  clock_end timestamptz;
  elapsed_ms integer;
  limit_ms integer;
  correct_choice integer;
  hit boolean;
  earned integer;
  mark text;
  remaining_ms integer;
begin
  -- Bloquea la partida: las respuestas de los dos suman en la misma fila.
  select * into d from public.live_duels
  where id = answer_live_question.duel_id and uid in (challenger_id, opponent_id)
  for update;
  if not found then
    raise exception 'duelo no encontrado' using errcode = 'no_data_found';
  end if;
  if d.status <> 'active' then
    raise exception 'duelo no activo' using errcode = 'P0001', hint = 'live_not_active';
  end if;

  select * into a from public.live_duel_answers as la
  where la.duel_id = d.id and la.player_id = uid and la.position = question_position
  for update;
  if not found or a.answered_at is not null then
    raise exception 'pregunta no disponible' using errcode = 'P0001', hint = 'question_unavailable';
  end if;
  select lq.answer_order into shown_order from public.live_duel_questions as lq
  where lq.duel_id = d.id and lq.position = a.position;
  if choice is not null and (choice < 0 or choice >= cardinality(shown_order)) then
    raise exception 'respuesta no válida' using errcode = 'check_violation';
  end if;

  -- La pregunta dura 6 s o lo que le quedara al reloj del jugador, lo que acabe antes.
  clock_end := public.live_clock_end(d, uid);
  elapsed_ms := public.live_ms(answered_ts - a.served_at);
  limit_ms := least(6000, public.live_ms(clock_end - a.served_at));
  correct_choice := array_position(shown_order, 1::smallint) - 1;
  hit := choice is not distinct from correct_choice and elapsed_ms <= limit_ms + grace_ms;
  earned := public.live_points(hit, elapsed_ms);
  mark := public.answer_mark(answered_ts, choice::smallint, hit);

  update public.live_duel_answers as la
  set answered_at = answered_ts, chosen = choice, is_correct = hit, points = earned,
      credited = answered_ts < clock_end
  where la.duel_id = d.id and la.player_id = uid and la.position = a.position;

  update public.live_duels
  set challenger_score = challenger_score + case when uid = challenger_id then earned else 0 end,
      opponent_score = opponent_score + case when uid = opponent_id then earned else 0 end,
      challenger_recent = case when uid = challenger_id
        then (challenger_recent || mark)[greatest(1, cardinality(challenger_recent) + 2 - recent_size):]
        else challenger_recent end,
      opponent_recent = case when uid = opponent_id
        then (opponent_recent || mark)[greatest(1, cardinality(opponent_recent) + 2 - recent_size):]
        else opponent_recent end
  where id = d.id;

  remaining_ms := greatest(0, public.live_ms(public.live_clock_end(d, uid) - clock_timestamp()));
  return jsonb_build_object(
    'correctIndex', correct_choice,
    'isCorrect', hit,
    'points', earned,
    'remainingMs', remaining_ms,
    'done', remaining_ms = 0 or a.position + 1 >= d.question_count
  );
end;
$$;
