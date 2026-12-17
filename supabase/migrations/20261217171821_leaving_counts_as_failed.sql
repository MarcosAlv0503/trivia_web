-- Salir a mitad (aprobado el 2026-12-17): solo la rápida (solitario y local) se puede continuar más tarde.
-- - Duelo por turnos y relámpago: volver a pedir una pregunta ya servida (has salido y vuelto) la da por fallada y
--   sirve la siguiente. Así no hay forma de salir a buscar la respuesta y volver a ella. Dentro de los 2 s
--   siguientes a servirla se devuelve la misma (doble toque o dos peticiones a la vez).
-- - Reto diario: no se puede dejar a medias. Al volver, close_started_daily lo cierra: la pregunta que estaba servida
--   cuenta como fallada y las que no llegó a ver se quedan sin responder (fallo en sus cuadritos, 0 puntos, pero
--   fuera de las estadísticas y del % de acierto de esas preguntas, porque no las vio). Da la XP de lo conseguido.

-- Duelo por turnos. Resto igual que en question_pipeline.
create or replace function public.serve_duel_question(duel_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  reserve_window constant interval := '2 seconds';
  uid uuid := public.current_player_id();
  d public.duels := public.lock_active_duel(serve_duel_question.duel_id, uid);
  p public.duel_plays;
begin
  if public.duel_next_action(d, uid) <> 'answer' then
    raise exception 'no tienes preguntas pendientes' using errcode = 'P0001', hint = 'not_your_action';
  end if;

  select * into p from public.duel_plays as dp
  where dp.duel_id = d.id and dp.player_id = uid and dp.answered_at is null
  order by dp.round, dp.slot
  limit 1
  for update;

  -- Ha salido y ha vuelto: la que tenía en pantalla cuenta como fallada (puede acabar el turno o el duelo).
  if p.served_at is not null and clock_timestamp() - p.served_at > reserve_window then
    perform public.answer_duel_question(d.id, p.round, p.slot, null);
    select * into d from public.duels where id = d.id;
    if d.status <> 'active' or public.duel_next_action(d, uid) <> 'answer' then
      return null;
    end if;
    select * into p from public.duel_plays as dp
    where dp.duel_id = d.id and dp.player_id = uid and dp.answered_at is null
    order by dp.round, dp.slot
    limit 1
    for update;
  end if;

  if p.served_at is null then
    update public.duel_plays as dp set served_at = clock_timestamp()
    where dp.duel_id = d.id and dp.round = p.round and dp.slot = p.slot and dp.player_id = uid
    returning * into p;
  end if;

  return (
    select jsonb_build_object(
      'round', p.round,
      'slot', p.slot,
      'timeLimitMs', 15000,
      'elapsedMs', floor(extract(epoch from clock_timestamp() - p.served_at) * 1000)::integer,
      'category', jsonb_build_object('id', c.id, 'name', coalesce(ct.name, c.id), 'color', c.color),
      'topical', q.topical,
      'prompt', t.prompt,
      'answers', (
        select jsonb_agg(t.answers[o.idx] order by o.ord)
        from unnest(p.answer_order) with ordinality as o (idx, ord)
      )
    )
    from public.question_translations as t
    join public.questions as q on q.id = t.question_id
    join public.duel_rounds as r on r.duel_id = p.duel_id and r.round = p.round
    join public.categories as c on c.id = r.category_id
    left join public.category_translations as ct on ct.category_id = c.id and ct.locale = p.locale
    where t.question_id = p.question_id and t.locale = p.locale
  );
end;
$$;

-- Relámpago. Resto igual que en live_duels.
create or replace function public.serve_live_question(duel_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  reserve_window constant interval := '2 seconds';
  uid uuid := public.current_player_id();
  d public.live_duels;
  a public.live_duel_answers;
  has_open boolean;
  answered integer;
  clock_end timestamptz;
  my_locale text;
begin
  select * into d from public.live_duels
  where id = serve_live_question.duel_id and uid in (challenger_id, opponent_id);
  if not found then
    raise exception 'duelo no encontrado' using errcode = 'no_data_found';
  end if;
  if d.status <> 'active' then
    raise exception 'duelo no activo' using errcode = 'P0001', hint = 'live_not_active';
  end if;
  if clock_timestamp() < d.starts_at then
    raise exception 'aún no ha empezado' using errcode = 'P0001', hint = 'live_not_started';
  end if;

  select * into a from public.live_duel_answers as la
  where la.duel_id = d.id and la.player_id = uid and la.answered_at is null;
  has_open := found;
  -- Ha salido y ha vuelto: la que tenía en pantalla cuenta como fallada.
  if has_open and clock_timestamp() - a.served_at > reserve_window then
    perform public.answer_live_question(d.id, a.position, null);
    has_open := false;
  end if;

  clock_end := public.live_clock_end(d, uid);
  if not has_open then
    select count(*) into answered from public.live_duel_answers as la
    where la.duel_id = d.id and la.player_id = uid;
    if answered >= d.question_count or clock_timestamp() >= clock_end then
      raise exception 'se acabó tu tiempo' using errcode = 'P0001', hint = 'live_time_up';
    end if;
    -- Dos peticiones a la vez: la segunda no inserta y lee la de la primera.
    insert into public.live_duel_answers (duel_id, player_id, position, served_at)
    values (d.id, uid, answered, clock_timestamp())
    on conflict do nothing;
    select * into a from public.live_duel_answers as la
    where la.duel_id = d.id and la.player_id = uid and la.position = answered;
  end if;

  my_locale := case when uid = d.challenger_id then d.challenger_locale else d.opponent_locale end;
  return (
    select jsonb_build_object(
      'position', a.position,
      'timeLimitMs', 6000,
      'elapsedMs', public.live_ms(clock_timestamp() - a.served_at),
      'remainingMs', greatest(0, public.live_ms(clock_end - clock_timestamp())),
      'category', jsonb_build_object('id', c.id, 'name', ct.name, 'color', c.color),
      'topical', q.topical,
      'prompt', t.prompt,
      'answers', (
        select jsonb_agg(t.answers[o.idx] order by o.ord)
        from unnest(lq.answer_order) with ordinality as o (idx, ord)
      )
    )
    from public.live_duel_questions as lq
    join public.questions as q on q.id = lq.question_id
    join public.question_translations as t on t.question_id = q.id and t.locale = my_locale
    join public.categories as c on c.id = q.category_id
    join public.category_translations as ct on ct.category_id = c.id and ct.locale = my_locale
    where lq.duel_id = d.id and lq.position = a.position
  );
end;
$$;

-- Reto diario: cierra el de hoy si ya se ha servido alguna pregunta y sigue sin terminar. La llaman la portada (quien
-- está en ella ha salido del reto) y la pantalla del reto al cargarse (recargar o volver). Devuelve si lo ha cerrado.
create function public.close_started_daily()
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := public.current_player_id();
  m public.quick_matches;
begin
  select * into m from public.quick_matches
  where owner_id = uid and daily_day = public.daily_today() and finished_at is null
  for update;
  if not found or not exists (
    select 1 from public.quick_match_rounds where match_id = m.id and served_at is not null
  ) then
    return false;
  end if;

  update public.quick_match_rounds
  set answered_at = clock_timestamp(), chosen = null, is_correct = false, points = 0
  where match_id = m.id and served_at is not null and answered_at is null;
  -- Dispara la XP (quick_matches_grant_xp) con los puntos conseguidos.
  update public.quick_matches set finished_at = now() where id = m.id;
  return true;
end;
$$;

revoke execute on function public.close_started_daily() from public, anon;
grant execute on function public.close_started_daily() to authenticated;

-- Una partida terminada no sirve más preguntas (un reto cerrado deja preguntas sin responder). Resto igual que en
-- quick_extended_time.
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
  if not found or m.finished_at is not null then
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
