-- Cajas de resultado junto a los puntos: acierto, fallo, sin responder y pendiente en la rápida, el duelo y el
-- relámpago. Se ejecuta con `pnpm db:test`; todo se deshace al final. Mismo esquema que leaving.test.sql.
begin;
select plan(9);

-- Fixtures -----------------------------------------------------------------------------------------
update public.questions set status = 'rejected';

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-00000000000a', 'alice@test.local'),
  ('00000000-0000-0000-0000-00000000000b', 'bob@test.local');
insert into public.profiles (id, username, avatar_id, locale, terms_version) values
  ('00000000-0000-0000-0000-00000000000a', 'alice', 'axolotl-pink', 'es', 1),
  ('00000000-0000-0000-0000-00000000000b', 'bob', 'axolotl-gold', 'es', 1);
insert into public.friendships (requester_id, addressee_id, status) values
  ('00000000-0000-0000-0000-00000000000a', '00000000-0000-0000-0000-00000000000b', 'accepted');

create function pg_temp.as_user(name text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object(
    'sub', case name when 'alice' then '00000000-0000-0000-0000-00000000000a'
                     else '00000000-0000-0000-0000-00000000000b' end,
    'role', 'authenticated')::text, true);
  select null::void;
$$;

-- La respuesta correcta o una incorrecta, según el orden barajado (dos respuestas por pregunta).
create function pg_temp.pick(answer_order smallint[], right_one boolean) returns integer language sql as $$
  select case when right_one then array_position(answer_order, 1::smallint) - 1
              else 2 - array_position(answer_order, 1::smallint) end;
$$;

select public.import_questions((
  select jsonb_agg(jsonb_build_object(
    'externalId', 'x-' || i, 'category', 'geography', 'difficulty', 'easy', 'status', 'approved', 'source', 'manual',
    'translations', jsonb_build_object('es', jsonb_build_object(
      'prompt', '¿' || i || '?', 'correct', 'Sí', 'wrong', jsonb_build_array('No')))))
  from generate_series(1, 25) as i
));

select is(
  array[public.answer_mark(now(), 0::smallint, true), public.answer_mark(now(), 1::smallint, false),
        public.answer_mark(now(), null, false), public.answer_mark(null, null, null)],
  array['hit', 'miss', 'none', null],
  'answer_mark: acierto, fallo, sin responder y pendiente'
);

-- Rápida ---------------------------------------------------------------------------------------------
select pg_temp.as_user('alice');
select set_config('test.quick', public.start_quick_match('easy')::text, true);
select public.serve_quick_question(current_setting('test.quick')::uuid);
select public.answer_quick_question(current_setting('test.quick')::uuid, 0, (
  select pg_temp.pick(answer_order, true) from public.quick_match_rounds
  where match_id = current_setting('test.quick')::uuid and position = 0));
select public.serve_quick_question(current_setting('test.quick')::uuid);
select public.answer_quick_question(current_setting('test.quick')::uuid, 1, (
  select pg_temp.pick(answer_order, false) from public.quick_match_rounds
  where match_id = current_setting('test.quick')::uuid and position = 1));
select public.serve_quick_question(current_setting('test.quick')::uuid);
select public.answer_quick_question(current_setting('test.quick')::uuid, 2, null);
select is(
  public.get_quick_match(current_setting('test.quick')::uuid) #> '{players,0,results}',
  '["hit", "miss", "none", null, null, null, null]'::jsonb,
  'rápida: las 7 del jugador, con las pendientes vacías'
);

-- Duelo por turnos -----------------------------------------------------------------------------------
select set_config('test.duel', public.start_duel('00000000-0000-0000-0000-00000000000b', 'easy', 3)::text, true);
select public.spin_duel_round(current_setting('test.duel')::uuid);
select public.serve_duel_question(current_setting('test.duel')::uuid);
select public.answer_duel_question(current_setting('test.duel')::uuid, 1, 1, (
  select pg_temp.pick(answer_order, true) from public.duel_plays
  where duel_id = current_setting('test.duel')::uuid and player_id = '00000000-0000-0000-0000-00000000000a'
    and slot = 1));
select public.serve_duel_question(current_setting('test.duel')::uuid);
select public.answer_duel_question(current_setting('test.duel')::uuid, 1, 2, null);
select is(
  public.get_duel(current_setting('test.duel')::uuid) #> '{rounds,0,myResults}',
  '["hit", "none", null]'::jsonb,
  'duelo: las 3 de la ronda, por orden'
);
select pg_temp.as_user('bob');
select is(
  public.get_duel(current_setting('test.duel')::uuid) #> '{rounds,0,opponentResults}',
  '["hit", "none", null]'::jsonb,
  'duelo: el rival ve las cajas de lo ya respondido'
);
select ok(
  coalesce(public.get_duel(current_setting('test.duel')::uuid) #> '{rounds,0,myResults}', '[]')
    <@ '[null]'::jsonb,
  'duelo: lo que aún no has jugado queda pendiente'
);

-- Relámpago ------------------------------------------------------------------------------------------
select public.touch_presence(false);
select pg_temp.as_user('alice');
select set_config('test.live', public.invite_live_duel('00000000-0000-0000-0000-00000000000b', 'easy')::text, true);
select pg_temp.as_user('bob');
select public.answer_live_invite(current_setting('test.live')::uuid, true);
update public.live_duels set starts_at = clock_timestamp() - interval '1 second'
where id = current_setting('test.live')::uuid;
select pg_temp.as_user('alice');

-- Acierta la primera, falla cuatro y deja correr el tiempo en la sexta.
create function pg_temp.live_answer(right_one boolean, timed_out boolean) returns void language plpgsql as $$
declare
  pos integer := (public.serve_live_question(current_setting('test.live')::uuid) ->> 'position')::integer;
begin
  perform public.answer_live_question(current_setting('test.live')::uuid, pos, case when timed_out then null else (
    select pg_temp.pick(q.answer_order, right_one) from public.live_duel_questions as q
    where q.duel_id = current_setting('test.live')::uuid and q.position = pos) end);
end;
$$;
select pg_temp.live_answer(true, false);
select is(public.get_live_duel(current_setting('test.live')::uuid) #> '{me,recent}', '["hit"]'::jsonb,
  'relámpago: cada respuesta suma su caja');
select pg_temp.live_answer(false, false) from generate_series(1, 4);
select pg_temp.live_answer(false, true);
select is(public.get_live_duel(current_setting('test.live')::uuid) #> '{me,recent}',
  '["miss", "miss", "miss", "miss", "none"]'::jsonb,
  'relámpago: solo las 5 últimas, de la más antigua a la más reciente');
select is(
  (select challenger_recent from public.live_duels where id = current_setting('test.live')::uuid),
  array['miss', 'miss', 'miss', 'miss', 'none'],
  'relámpago: van en la fila del duelo, para que el rival las reciba en vivo'
);
select pg_temp.as_user('bob');
select is(public.get_live_duel(current_setting('test.live')::uuid) #> '{opponent,recent}',
  '["miss", "miss", "miss", "miss", "none"]'::jsonb,
  'relámpago: el rival ve tus cajas');

select * from finish();
rollback;
