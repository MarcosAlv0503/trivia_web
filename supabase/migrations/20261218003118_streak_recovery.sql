-- Racha: recuperación con el reto de ayer (CLAUDE.md, "Racha aprobada (2026-12-18)"). Si ayer no contó (solo un día)
-- y anteayer sí, hoy hasta las 00:00 se puede jugar el reto de ayer: con 4 aciertos o más, ayer cuenta; con menos, la
-- racha se rompe. Una vez cada 7 días, salga bien o mal. Es una partida del reto de ayer marcada con recovered_at;
-- como el reto, sin salida: si se deja a medias, al volver se cierra. Da XP y cuenta en las estadísticas (triggers de
-- siempre), pero no sale en "Tus amigos hoy" ni en "Mejor que el X %", que solo miran el reto de hoy.

-- Cuándo empezó la recuperación (null = reto normal). Su día de España es el día del intento.
alter table public.quick_matches
  add column recovered_at timestamptz,
  add constraint quick_matches_recovery_check check (recovered_at is null or daily_day is not null);

create index quick_matches_recovery_idx on public.quick_matches (owner_id, recovered_at)
  where recovered_at is not null;

-- Racha que acaba en `last`: días seguidos hacia atrás desde él que cuentan para a (y para b, si se da).
create function public.streak_run(a uuid, b uuid, last date)
returns integer
language sql
stable
set search_path = ''
as $$
  with recursive run (day) as (
    select last where public.streak_counts(a, b, last)
    union all
    select run.day - 1 from run where public.streak_counts(a, b, run.day - 1)
  )
  select count(*)::integer from run;
$$;

-- Igual que en streak_days, con streak_run.
create or replace function public.streak_current(a uuid, b uuid default null)
returns integer
language sql
stable
set search_path = ''
as $$
  select public.streak_run(a, b, case
    when public.streak_counts(a, b, public.daily_today()) then public.daily_today()
    else public.daily_today() - 1
  end);
$$;

-- Si hoy se le ofrece recuperar ayer: ayer no cuenta, anteayer sí y no ha intentado ninguna en los últimos 7 días
-- (tampoco hoy).
create function public.streak_recoverable(player uuid)
returns boolean
language sql
stable
set search_path = ''
as $$
  select not public.streak_counts(player, null, public.daily_today() - 1)
    and public.streak_counts(player, null, public.daily_today() - 2)
    and not exists (
      select 1 from public.quick_matches as m
      where m.owner_id = player and m.recovered_at is not null
        and (m.recovered_at at time zone 'Europe/Madrid')::date > public.daily_today() - 7
    );
$$;

-- La recuperación solo cuenta con 4 aciertos o más. Resto igual que en streak_days.
create or replace function public.daily_streak_day()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.recovered_at is not null
    and (select count(*) from public.quick_match_rounds where match_id = new.id and is_correct) < 4 then
    return null;
  end if;
  insert into public.streak_days (player_id, day) values (new.owner_id, new.daily_day) on conflict do nothing;
  return null;
end;
$$;

-- El reto de un día; lo crea el primero que lo pide. Para hoy o, en la recuperación, para ayer (si nadie lo jugó, no
-- existe). Su número sigue saliendo del primer reto: al recuperar siempre hubo reto anteayer, así que nunca se crea
-- uno anterior al primero. Resto igual que ensure_daily_challenge() en daily_challenge.
create function public.ensure_daily_challenge(challenge_day date)
returns public.daily_challenges
language plpgsql
security definer
set search_path = ''
as $$
declare
  difficulties constant text[] := array['easy', 'easy', 'medium', 'medium', 'medium', 'hard', 'hard'];
  ch public.daily_challenges;
  cats text[];
  picked uuid[] := '{}';
  qid uuid;
begin
  select * into ch from public.daily_challenges where day = challenge_day;
  if found then
    return ch;
  end if;
  -- Dos peticiones a la vez: la segunda espera a la primera y lee su reto.
  perform pg_advisory_xact_lock(hashtext('daily_challenge'));
  select * into ch from public.daily_challenges where day = challenge_day;
  if found then
    return ch;
  end if;

  select array_agg(c.id) into cats from (
    select c.id from public.categories as c
    where c.is_active
      and (select count(*) from public.category_translations as ct where ct.category_id = c.id) = 2
    order by random()
    limit 7
  ) as c;

  for i in 1 .. coalesce(cardinality(cats), 0) loop
    select q.id into qid
    from public.questions as q
    where q.category_id = cats[i] and public.is_playable(q)
      and (select count(*) from public.question_translations as t where t.question_id = q.id) = 2
    order by q.difficulty = difficulties[i] desc,
      (select max(d.day) from public.daily_challenges as d where q.id = any (d.question_ids)) nulls first,
      random()
    limit 1;
    if found then
      picked := picked || qid;
    end if;
  end loop;

  if cardinality(picked) < 7 then
    raise exception 'no hay suficientes preguntas' using errcode = 'P0001', hint = 'not_enough_questions';
  end if;

  insert into public.daily_challenges (day, number, question_ids)
  values (
    challenge_day,
    challenge_day - coalesce((select min(day) from public.daily_challenges), challenge_day) + 1,
    picked
  )
  returning * into ch;
  return ch;
end;
$$;

create or replace function public.ensure_daily_challenge()
returns public.daily_challenges
language sql
security definer
set search_path = ''
as $$
  select public.ensure_daily_challenge(public.daily_today());
$$;

revoke execute on function public.ensure_daily_challenge(date) from public, anon, authenticated;
revoke execute on function public.streak_run(uuid, uuid, date) from public, anon, authenticated;
revoke execute on function public.streak_recoverable(uuid) from public, anon, authenticated;

-- Empieza (o retoma) la recuperación de hoy: el reto de ayer. Si el jugador lo empezó ayer y cambió el día sin
-- terminarlo, sigue esa misma partida (un intento por jugador y día de reto): lo ya respondido se queda y la pregunta
-- que quedó en pantalla cuenta como fallada, como al salir. Devuelve el id de la partida.
create function public.start_recovery_match()
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := public.current_player_id();
  today date := public.daily_today();
  host public.profiles;
  ch public.daily_challenges;
  m public.quick_matches;
  new_match_id uuid;
begin
  select * into m from public.quick_matches
  where daily_day = today - 1 and owner_id = uid and recovered_at is not null
    and (recovered_at at time zone 'Europe/Madrid')::date = today;
  if found then
    return m.id;
  end if;
  if not public.streak_recoverable(uid) then
    raise exception 'no se puede recuperar la racha' using errcode = 'P0001', hint = 'recovery_unavailable';
  end if;
  ch := public.ensure_daily_challenge(today - 1);

  update public.quick_matches set recovered_at = clock_timestamp()
  where daily_day = ch.day and owner_id = uid and finished_at is null
  returning * into m;
  if found then
    update public.quick_match_rounds
    set answered_at = clock_timestamp(), chosen = null, is_correct = false, points = 0
    where match_id = m.id and served_at is not null and answered_at is null;
    -- Si esa era la última, la recuperación ya ha terminado (XP y, con 4 aciertos, el día).
    if not exists (select 1 from public.quick_match_rounds where match_id = m.id and answered_at is null) then
      update public.quick_matches set finished_at = now() where id = m.id;
    end if;
    return m.id;
  end if;

  select * into host from public.profiles where id = uid;
  insert into public.quick_matches (owner_id, locale, difficulty, player_count, daily_day, recovered_at)
  values (uid, host.locale, null, 1, ch.day, clock_timestamp())
  on conflict (daily_day, owner_id) where daily_day is not null do nothing
  returning id into new_match_id;
  -- Otra petición simultánea la acaba de crear.
  if new_match_id is null then
    select id into new_match_id from public.quick_matches where daily_day = ch.day and owner_id = uid;
    return new_match_id;
  end if;

  insert into public.quick_match_players (match_id, seat, name, avatar_id)
  values (new_match_id, 0, host.username, host.avatar_id);

  insert into public.quick_match_rounds (match_id, position, question_id, answer_order)
  select new_match_id, (q.ord - 1)::smallint, q.id,
    (select array_agg(i::smallint order by random())
     from generate_series(1, (select cardinality(t.answers) from public.question_translations as t
                              where t.question_id = q.id and t.locale = host.locale)) as i)
  from unnest(ch.question_ids) with ordinality as q (id, ord);

  return new_match_id;
end;
$$;

revoke execute on function public.start_recovery_match() from public, anon;
grant execute on function public.start_recovery_match() to authenticated;

-- Cierra también la recuperación de hoy empezada (con alguna pregunta servida desde que empezó: lo de ayer no cuenta).
-- Resto igual que en leaving_counts_as_failed.
create or replace function public.close_started_daily()
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := public.current_player_id();
  today date := public.daily_today();
  m public.quick_matches;
  closed boolean := false;
begin
  for m in
    select * from public.quick_matches
    where owner_id = uid and daily_day in (today, today - 1) and finished_at is null
      and (daily_day = today or (recovered_at at time zone 'Europe/Madrid')::date = today)
    for update
  loop
    if exists (
      select 1 from public.quick_match_rounds
      where match_id = m.id and served_at >= coalesce(m.recovered_at, '-infinity')
    ) then
      update public.quick_match_rounds
      set answered_at = clock_timestamp(), chosen = null, is_correct = false, points = 0
      where match_id = m.id and served_at is not null and answered_at is null;
      -- Dispara la XP (quick_matches_grant_xp) y la racha (quick_matches_streak_day).
      update public.quick_matches set finished_at = now() where id = m.id;
      closed := true;
    end if;
  end loop;
  return closed;
end;
$$;

-- La recuperación de hoy sigue sirviendo preguntas del reto de ayer. Resto igual que en leaving_counts_as_failed.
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
  if m.daily_day <> public.daily_today()
    and (m.recovered_at is null or (m.recovered_at at time zone 'Europe/Madrid')::date <> public.daily_today()) then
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

-- get_daily añade la racha y la recuperación:
--   streak: { current, best, today (si hoy ya cuenta) }
--   recovery: null, o { number (del reto de ayer), days (la racha que se salva: la que acaba anteayer),
--             match: null o la partida (como match, sin betterThan), saved: null hasta terminarla o si ayer cuenta }
-- Se ofrece si streak_recoverable; tras intentarla hoy, recovery trae su partida. Resto igual que en
-- daily_better_than.
create or replace function public.get_daily()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := public.current_player_id();
  today date := public.daily_today();
  viewer_locale text := (select locale from public.profiles where id = uid);
  ch public.daily_challenges := public.ensure_daily_challenge();
  m public.quick_matches;
  rm public.quick_matches;
  mine jsonb;
  recovery jsonb;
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

  select * into rm from public.quick_matches
  where daily_day = today - 1 and owner_id = uid and recovered_at is not null
    and (recovered_at at time zone 'Europe/Madrid')::date = today;
  if rm.id is not null or public.streak_recoverable(uid) then
    recovery := jsonb_build_object(
      'number', today - 1 - (select min(day) from public.daily_challenges) + 1,
      'days', public.streak_run(uid, null, today - 2),
      'match', case when rm.id is not null then public.daily_result(rm, viewer_locale) || jsonb_build_object(
        'id', rm.id,
        'finished', rm.finished_at is not null,
        'xp', public.xp_gain(uid, rm.id, null)
      ) end,
      'saved', case when rm.finished_at is not null then public.streak_counts(uid, null, today - 1) end
    );
  end if;

  return jsonb_build_object(
    'number', ch.number,
    'match', mine,
    'streak', jsonb_build_object(
      'current', public.streak_current(uid),
      'best', public.streak_best(uid),
      'today', public.streak_counts(uid, null, today)
    ),
    'recovery', recovery,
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
