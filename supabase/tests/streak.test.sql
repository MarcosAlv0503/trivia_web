-- Racha diaria. Se ejecuta con `pnpm db:test`; todo se deshace al final.
begin;
select plan(15);

-- Historial: todo reto terminado antes de esta migración cuenta (lo rellena la migración; después, el trigger).
select is(
  (select count(*) from public.quick_matches as m
   where m.daily_day is not null and m.finished_at is not null
     and not exists (select 1 from public.streak_days as s where s.player_id = m.owner_id and s.day = m.daily_day)),
  0::bigint, 'historial: todo reto terminado cuenta');

-- Fixtures (como postgres) -------------------------------------------------------------------------
update public.questions set status = 'rejected';
delete from public.quick_matches where daily_day is not null;
delete from public.daily_challenges;
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-00000000000a', 'alice@test.local'),
  ('00000000-0000-0000-0000-00000000000b', 'bob@test.local');
insert into public.profiles (id, username, avatar_id, locale, terms_version) values
  ('00000000-0000-0000-0000-00000000000a', 'alice', 'axolotl-pink', 'es', 1),
  ('00000000-0000-0000-0000-00000000000b', 'bob', 'axolotl-gold', 'es', 1);
select public.import_questions((
  select jsonb_agg(jsonb_build_object(
    'externalId', format('s-%s-%s', c.id, d), 'category', c.id, 'difficulty', d,
    'status', 'approved', 'source', 'manual',
    'translations', jsonb_build_object(
      'es', jsonb_build_object('prompt', '¿?', 'correct', 'Sí', 'wrong', jsonb_build_array('No')),
      'en', jsonb_build_object('prompt', '?', 'correct', 'Yes', 'wrong', jsonb_build_array('No')))))
  from public.categories as c, unnest(array['easy', 'medium', 'hard']) as d
));

create function pg_temp.as_user(id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', id, 'role', 'authenticated')::text, true);
  select null::void;
$$;
-- Días (relativos a hoy) que cuentan para alice.
create function pg_temp.alice_days(offsets integer[]) returns void language sql as $$
  delete from public.streak_days where player_id = '00000000-0000-0000-0000-00000000000a';
  insert into public.streak_days (player_id, day)
  select '00000000-0000-0000-0000-00000000000a', public.daily_today() + o from unnest(offsets) as o;
$$;

-- Qué cuenta -----------------------------------------------------------------------------------------
set local role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-00000000000a');
select set_config('test.daily', public.start_daily_match()::text, true);
select set_config('test.quick', public.start_quick_match('easy')::text, true);
select public.serve_quick_question(current_setting('test.daily')::uuid);
-- Sale a mitad y vuelve: el reto se cierra con lo que lleve y el día cuenta.
select public.close_started_daily();
reset role;
select is((select array_agg(day) from public.streak_days where player_id = '00000000-0000-0000-0000-00000000000a'),
  array[public.daily_today()], 'el reto terminado (también el cerrado al salir) cuenta como día');
update public.quick_matches set finished_at = now() where id = current_setting('test.quick')::uuid;
select is((select count(*) from public.streak_days where player_id = '00000000-0000-0000-0000-00000000000a'),
  1::bigint, 'una rápida no cuenta');

-- Racha actual y mejor -------------------------------------------------------------------------------
select pg_temp.alice_days(array[-3, -2, -1, 0]);
select is(public.streak_current('00000000-0000-0000-0000-00000000000a'), 4, 'días seguidos hasta hoy');
select pg_temp.alice_days(array[-3, -2, -1]);
select is(public.streak_current('00000000-0000-0000-0000-00000000000a'), 3,
  'hoy aún pendiente: la racha sigue viva hasta las 00:00');
select pg_temp.alice_days(array[-5, -4, -2, -1, 0]);
select is(public.streak_current('00000000-0000-0000-0000-00000000000a'), 3, 'un hueco corta la racha');
select pg_temp.alice_days(array[-3, -2]);
select is(public.streak_current('00000000-0000-0000-0000-00000000000a'), 0, 'sin hoy ni ayer, la racha está rota');
select pg_temp.alice_days(array[-40, -39, -38, -37, -36, -2, -1]);
select is(public.streak_best('00000000-0000-0000-0000-00000000000a'), 5, 'mejor racha: la isla más larga');
select is(public.streak_best('00000000-0000-0000-0000-00000000000b'), 0, 'sin días, mejor racha 0');

-- Racha compartida -----------------------------------------------------------------------------------
insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000000c', 'carol@test.local');
insert into public.profiles (id, username, avatar_id, locale, terms_version)
values ('00000000-0000-0000-0000-00000000000c', 'carol', 'axolotl-gold', 'es', 1);
insert into public.friendships (requester_id, addressee_id, status) values
  ('00000000-0000-0000-0000-00000000000a', '00000000-0000-0000-0000-00000000000b', 'accepted'),
  ('00000000-0000-0000-0000-00000000000c', '00000000-0000-0000-0000-00000000000a', 'pending');
select pg_temp.alice_days(array[-6, -4, -3, -2, -1, 0]);
insert into public.streak_days (player_id, day)
select '00000000-0000-0000-0000-00000000000b', public.daily_today() + o from unnest(array[-6, -5, -3, -2, -1, 0]) as o;
set local role authenticated;
select is(public.list_friends() #> '{friends,0,streak}', '{"days": 4, "today": true}'::jsonb,
  'compartida: días seguidos que cuentan para los dos, hasta hoy');
reset role;
delete from public.streak_days where player_id = '00000000-0000-0000-0000-00000000000b' and day = public.daily_today();
set local role authenticated;
select is(public.list_friends() #> '{friends,0,streak}', '{"days": 3, "today": false}'::jsonb,
  'si hoy aún falta uno, la compartida sigue viva hasta las 00:00');
select is(public.list_friends() #> '{incoming,0,streak}', 'null'::jsonb, 'las solicitudes no tienen racha');
reset role;
select pg_temp.alice_days(array[-1, 0]);
insert into public.streak_days (player_id, day)
select '00000000-0000-0000-0000-00000000000b', public.daily_today() + o from unnest(array[-4, 0]) as o;
set local role authenticated;
select is(public.list_friends() #> '{friends,0,streak}', '{"days": 2, "today": true}'::jsonb,
  'la compartida no pasa de la racha propia aunque el amigo lleve más');
reset role;

-- Permisos -------------------------------------------------------------------------------------------
set local role authenticated;
select throws_ok($$ select * from public.streak_days $$, '42501', null, 'el cliente no lee streak_days');
select throws_ok($$ select public.streak_current('00000000-0000-0000-0000-00000000000b') $$, '42501', null,
  'el cliente no calcula rachas ajenas');

select * from finish();
rollback;
