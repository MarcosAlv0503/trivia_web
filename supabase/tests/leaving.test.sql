-- Salir a mitad: en los duelos la pregunta en pantalla cuenta como fallada y se sigue con la siguiente; el reto diario
-- se cierra con lo que lleve. Se ejecuta con `pnpm db:test`; todo se deshace al final. Como en friends_duels: las RPC
-- se llaman como postgres con el usuario simulado en request.jwt.claims; los relojes se mueven a mano.
begin;
select plan(12);

-- Fixtures -----------------------------------------------------------------------------------------
update public.questions set status = 'rejected';
-- Los retos que ya hubiera (p. ej. jugando en local) chocarían con el de hoy; se deshace con el rollback.
delete from public.quick_matches where daily_day is not null;
delete from public.daily_challenges;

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

select public.import_questions((
  select jsonb_agg(jsonb_build_object(
    'externalId', 'x-' || i, 'category', 'geography', 'difficulty', 'easy', 'status', 'approved', 'source', 'manual',
    'translations', jsonb_build_object('es', jsonb_build_object(
      'prompt', '¿' || i || '?', 'correct', 'Sí', 'wrong', jsonb_build_array('No')))))
  from generate_series(1, 25) as i
));

-- Duelo por turnos -----------------------------------------------------------------------------------
select pg_temp.as_user('alice');
select set_config('test.duel', public.start_duel('00000000-0000-0000-0000-00000000000b', 'easy', 3)::text, true);
select public.spin_duel_round(current_setting('test.duel')::uuid);
select public.serve_duel_question(current_setting('test.duel')::uuid);
select is(public.serve_duel_question(current_setting('test.duel')::uuid) ->> 'slot', '1',
  'pedirla otra vez enseguida devuelve la misma (doble toque)');

-- Sale y vuelve a los 5 s.
update public.duel_plays set served_at = clock_timestamp() - interval '5 seconds'
where duel_id = current_setting('test.duel')::uuid and player_id = '00000000-0000-0000-0000-00000000000a' and slot = 1;
select is(public.serve_duel_question(current_setting('test.duel')::uuid) ->> 'slot', '2',
  'al volver sigue con la siguiente pregunta...');
select is(
  (select row(is_correct, points)::text from public.duel_plays
   where duel_id = current_setting('test.duel')::uuid and player_id = '00000000-0000-0000-0000-00000000000a' and slot = 1),
  '(f,0)', '...y la que tenía en pantalla cuenta como fallada');

select public.answer_duel_question(current_setting('test.duel')::uuid, 1, 2, null);
select public.serve_duel_question(current_setting('test.duel')::uuid);
update public.duel_plays set served_at = clock_timestamp() - interval '5 seconds'
where duel_id = current_setting('test.duel')::uuid and player_id = '00000000-0000-0000-0000-00000000000a' and slot = 3;
select is(public.serve_duel_question(current_setting('test.duel')::uuid), null,
  'si era la última del turno no hay más que servir...');
select is((select turn_number::integer from public.duels where id = current_setting('test.duel')::uuid), 2,
  '...y el turno pasa al rival');

-- Relámpago ------------------------------------------------------------------------------------------
select pg_temp.as_user('bob');
select public.touch_presence(false);
select pg_temp.as_user('alice');
select set_config('test.live', public.invite_live_duel('00000000-0000-0000-0000-00000000000b', 'easy')::text, true);
select pg_temp.as_user('bob');
select public.answer_live_invite(current_setting('test.live')::uuid, true);
update public.live_duels set starts_at = clock_timestamp() - interval '1 second'
where id = current_setting('test.live')::uuid;
select pg_temp.as_user('alice');
select public.serve_live_question(current_setting('test.live')::uuid);
update public.live_duel_answers set served_at = clock_timestamp() - interval '3 seconds'
where duel_id = current_setting('test.live')::uuid and position = 0;
select is(public.serve_live_question(current_setting('test.live')::uuid) ->> 'position', '1',
  'relámpago: al volver sigue con la siguiente pregunta...');
select is(
  (select row(is_correct, points)::text from public.live_duel_answers
   where duel_id = current_setting('test.live')::uuid and player_id = '00000000-0000-0000-0000-00000000000a'
     and position = 0),
  '(f,0)', '...y la que tenía en pantalla cuenta como fallada');

-- Reto diario ----------------------------------------------------------------------------------------
insert into public.daily_challenges (day, number, question_ids)
select public.daily_today(), 1, array_agg(id) from (
  select id from public.questions where external_id like 'x-%' order by external_id limit 7
) as q;
select set_config('test.daily', public.start_daily_match()::text, true);
select is(public.close_started_daily(), false, 'un reto sin ninguna pregunta servida no se cierra (aún no lo ha visto)');

select public.serve_quick_question(current_setting('test.daily')::uuid);
select public.answer_quick_question(current_setting('test.daily')::uuid, 0, (
  select array_position(answer_order, 1::smallint) - 1 from public.quick_match_rounds
  where match_id = current_setting('test.daily')::uuid and position = 0));
select public.serve_quick_question(current_setting('test.daily')::uuid);
select is(public.close_started_daily(), true, 'al volver a mitad, el reto se cierra');
select is(
  (select array_agg(row(is_correct, points)::text order by position) from public.quick_match_rounds
   where match_id = current_setting('test.daily')::uuid),
  array['(t,15)', '(f,0)', '(,)', '(,)', '(,)', '(,)', '(,)'],
  'la que estaba en pantalla cuenta como fallada; las que no vio quedan sin responder (fuera de las estadísticas)'
);
select ok(
  public.get_daily() #>> '{match,finished}' = 'true' and (public.get_daily() #>> '{match,xp,gained}')::integer = 17,
  'queda terminado y da la XP de lo conseguido (10 + 15 / 2)'
);
select throws_like($$ select public.serve_quick_question(current_setting('test.daily')::uuid) $$,
  'partida terminada', 'un reto cerrado no sirve más preguntas');

select * from finish();
rollback;
