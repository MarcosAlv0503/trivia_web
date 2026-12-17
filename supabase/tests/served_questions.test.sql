-- Historial único de preguntas servidas: ningún modo repite lo visto en otro. Se ejecuta con `pnpm db:test`; todo se
-- deshace al final. Como en friends_duels: las RPC se llaman como postgres con el usuario simulado en
-- request.jwt.claims. Cada bolsa de preguntas tiene el tamaño justo para que el resultado no dependa del azar.
begin;
select plan(7);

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

-- 13 fáciles, 27 normales y 10 difíciles, todas de la misma categoría y en español.
select public.import_questions((
  select jsonb_agg(jsonb_build_object(
    'externalId', format('s-%s-%s', d, i), 'category', 'geography', 'difficulty', d,
    'status', 'approved', 'source', 'manual',
    'translations', jsonb_build_object('es', jsonb_build_object(
      'prompt', format('¿%s %s?', d, i), 'correct', 'Sí', 'wrong', jsonb_build_array('No')))))
  from (values ('easy', 13), ('medium', 27), ('hard', 10)) as b (d, n), generate_series(1, b.n) as i
));

-- Juega una rápida entera (tiempo agotado en todas: lo que cuenta es haberlas servido).
create function pg_temp.play_quick(match uuid) returns void language plpgsql as $$
begin
  for i in 0 .. (public.get_quick_match(match) ->> 'total')::integer - 1 loop
    perform public.serve_quick_question(match);
    perform public.answer_quick_question(match, i, null);
  end loop;
end;
$$;
-- Responde las preguntas que le tocan ahora al usuario en un duelo.
create function pg_temp.answer_duel(duel uuid) returns void language plpgsql as $$
declare
  q jsonb;
begin
  while public.duel_next_action((select d from public.duels as d where d.id = duel), auth.uid()) = 'answer' loop
    q := public.serve_duel_question(duel);
    perform public.answer_duel_question(duel, (q ->> 'round')::integer, (q ->> 'slot')::integer, null);
  end loop;
end;
$$;
create function pg_temp.quick_questions(match uuid) returns uuid[] language sql as $$
  select array_agg(question_id) from public.quick_match_rounds where match_id = match
$$;
create function pg_temp.duel_questions(duel uuid, duel_round integer) returns uuid[] language sql as $$
  select array_agg(distinct question_id) from public.duel_plays where duel_id = duel and round = duel_round
$$;

-- Duelo por turnos: mira lo que han visto los dos -----------------------------------------------------
-- alice ve 7 de las 13 fáciles en una rápida; quedan 6 que nadie ha visto.
select pg_temp.as_user('alice');
select set_config('test.quick', public.start_quick_match('easy')::text, true);
select pg_temp.play_quick(current_setting('test.quick')::uuid);
select set_config('test.duel', public.start_duel('00000000-0000-0000-0000-00000000000b', 'easy', 3)::text, true);
select public.spin_duel_round(current_setting('test.duel')::uuid);
select ok(
  not (pg_temp.duel_questions(current_setting('test.duel')::uuid, 1) && pg_temp.quick_questions(current_setting('test.quick')::uuid)),
  'el duelo evita lo que quien gira ya vio en otro modo'
);
select pg_temp.answer_duel(current_setting('test.duel')::uuid);

-- bob responde la ronda 1 y gira: quedan 10 sin usar en el duelo, 7 de ellas vistas por alice.
select pg_temp.as_user('bob');
select pg_temp.answer_duel(current_setting('test.duel')::uuid);
select public.spin_duel_round(current_setting('test.duel')::uuid);
select ok(
  not (pg_temp.duel_questions(current_setting('test.duel')::uuid, 2) && pg_temp.quick_questions(current_setting('test.quick')::uuid)),
  'el duelo evita también lo que ya vio el rival'
);

-- Rápida: evita lo visto en un duelo ------------------------------------------------------------------
-- alice ve 3 de las 10 difíciles en un duelo; su rápida difícil (7) tiene que ser justo las otras 7.
select pg_temp.as_user('alice');
select set_config('test.hard_duel', public.start_duel('00000000-0000-0000-0000-00000000000b', 'hard', 3)::text, true);
select public.spin_duel_round(current_setting('test.hard_duel')::uuid);
select pg_temp.answer_duel(current_setting('test.hard_duel')::uuid);
select ok(
  not (pg_temp.quick_questions(public.start_quick_match('hard')) && pg_temp.duel_questions(current_setting('test.hard_duel')::uuid, 1)),
  'la rápida evita lo visto en un duelo'
);

-- Relámpago: lo visto en otro modo, al final de la reserva --------------------------------------------
select set_config('test.medium', public.start_quick_match('medium')::text, true);
select pg_temp.play_quick(current_setting('test.medium')::uuid);
select pg_temp.as_user('bob');
select public.touch_presence(false);
select pg_temp.as_user('alice');
select set_config('test.live', public.invite_live_duel('00000000-0000-0000-0000-00000000000b', 'medium')::text, true);
select is(
  (select array_agg(position >= 20) from public.live_duel_questions
   where duel_id = current_setting('test.live')::uuid
     and question_id = any (pg_temp.quick_questions(current_setting('test.medium')::uuid))),
  array_fill(true, array[7]),
  'el relámpago deja al final de la reserva lo que alguno de los dos ya vio en otro modo'
);

-- Lo servido en el relámpago y en el reto diario también cuenta -------------------------------------
select pg_temp.as_user('bob');
select public.answer_live_invite(current_setting('test.live')::uuid, true);
update public.live_duels set starts_at = clock_timestamp() - interval '1 second'
where id = current_setting('test.live')::uuid;
select pg_temp.as_user('alice');
select public.serve_live_question(current_setting('test.live')::uuid);
select ok(
  exists (
    select 1 from public.served_questions
    where player_id = '00000000-0000-0000-0000-00000000000a'
      and question_id = (select question_id from public.live_duel_questions
                         where duel_id = current_setting('test.live')::uuid and position = 0)
  ),
  'lo servido en el relámpago cuenta como visto'
);

insert into public.daily_challenges (day, number, question_ids)
select public.daily_today(), 1, array_agg(id) from (
  select id from public.questions where external_id like 's-easy-%' order by external_id limit 7
) as q;
select set_config('test.daily', public.start_daily_match()::text, true);
select public.serve_quick_question(current_setting('test.daily')::uuid);
select ok(
  exists (
    select 1 from public.served_questions as s
    join public.quick_match_rounds as r on r.question_id = s.question_id and r.served_at = s.served_at
    where s.player_id = '00000000-0000-0000-0000-00000000000a' and r.match_id = current_setting('test.daily')::uuid
  ),
  'lo servido en el reto diario cuenta como visto'
);

-- Permisos -------------------------------------------------------------------------------------------
set local role authenticated;
select throws_ok('select * from public.served_questions', '42501', null, 'el cliente no lee el historial');

select * from finish();
rollback;
