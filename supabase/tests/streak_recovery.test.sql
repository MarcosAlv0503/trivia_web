-- Racha: recuperación con el reto de ayer. Se ejecuta con `pnpm db:test`; todo se deshace al final. Como en leaving:
-- las RPC se llaman como postgres con el usuario simulado en request.jwt.claims; los relojes se mueven a mano.
begin;
select plan(27);

-- Fixtures -----------------------------------------------------------------------------------------
update public.questions set status = 'rejected';
delete from public.quick_matches where daily_day is not null;
delete from public.daily_challenges;
delete from public.streak_days;

-- a alice (recupera bien), b bob (ayer contó), c carol (sin anteayer), d dave (recupera mal), e erin (empezó ayer),
-- f frank (sale a mitad), 9 gina (intentó hace poco), 8 helen (recuperación de ayer, ya pasada).
insert into auth.users (id, email)
select format('00000000-0000-0000-0000-00000000000%s', c)::uuid, c || '@test.local'
from unnest(array['a', 'b', 'c', 'd', 'e', 'f', '9', '8']) as c;
insert into public.profiles (id, username, avatar_id, locale, terms_version)
select format('00000000-0000-0000-0000-00000000000%s', c)::uuid, 'player_' || c, 'axolotl-pink', 'es', 1
from unnest(array['a', 'b', 'c', 'd', 'e', 'f', '9', '8']) as c;
insert into public.friendships (requester_id, addressee_id, status) values
  ('00000000-0000-0000-0000-00000000000a', '00000000-0000-0000-0000-00000000000b', 'accepted');

select public.import_questions((
  select jsonb_agg(jsonb_build_object(
    'externalId', format('r-%s-%s', c.id, d), 'category', c.id, 'difficulty', d,
    'status', 'approved', 'source', 'manual',
    'translations', jsonb_build_object(
      'es', jsonb_build_object('prompt', '¿?', 'correct', 'Sí', 'wrong', jsonb_build_array('No')),
      'en', jsonb_build_object('prompt', '?', 'correct', 'Yes', 'wrong', jsonb_build_array('No')))))
  from public.categories as c, unnest(array['easy', 'medium', 'hard']) as d
));

-- Anteayer hubo reto (el #1). Ayer no jugó nadie: su reto no existe.
insert into public.daily_challenges (day, number, question_ids)
select public.daily_today() - 2, 1, (array_agg(q.id))[1:7] from public.questions as q where q.status = 'approved';

-- Días que cuentan, relativos a hoy.
insert into public.streak_days (player_id, day)
select format('00000000-0000-0000-0000-00000000000%s', p)::uuid, public.daily_today() + o
from (values ('a', -3), ('a', -2), ('b', -2), ('b', -1), ('c', -3), ('d', -2), ('e', -2), ('f', -2), ('9', -2),
             ('8', -3)) as v (p, o);

create function pg_temp.as_user(c text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object(
    'sub', format('00000000-0000-0000-0000-00000000000%s', c), 'role', 'authenticated')::text, true);
  select null::void;
$$;
-- Responde lo que quede; acierta las de posición menor que `hits` (la primera en pantalla es la correcta o no).
create function pg_temp.play(match uuid, hits integer) returns void language plpgsql as $$
declare
  pos smallint;
begin
  update public.quick_match_rounds
  set answer_order = case when position < hits then '{1,2}' else '{2,1}' end::smallint[]
  where match_id = match and answered_at is null;
  for pos in select position from public.quick_match_rounds where match_id = match and answered_at is null
    order by position loop
    perform public.serve_quick_question(match);
    perform public.answer_quick_question(match, pos, 0);
  end loop;
end;
$$;

-- Cuándo se ofrece --------------------------------------------------------------------------------------
select pg_temp.as_user('a');
select is(public.get_daily() -> 'streak', '{"current": 0, "best": 2, "today": false}'::jsonb,
  'sin ayer, la racha actual es 0 y hoy aún no cuenta');
select is(public.get_daily() -> 'recovery', '{"number": 2, "days": 2, "match": null, "saved": null}'::jsonb,
  'ayer no cuenta y anteayer sí: se ofrece recuperar el reto #2 para salvar 2 días');
select pg_temp.as_user('b');
select is(public.get_daily() -> 'recovery', 'null'::jsonb, 'si ayer contó, no hay nada que recuperar');
select pg_temp.as_user('c');
select is(public.get_daily() -> 'recovery', 'null'::jsonb, 'si anteayer no contó, no hay racha que recuperar');
select throws_like($$ select public.start_recovery_match() $$, 'no se puede recuperar la racha',
  'sin recuperación ofrecida no se puede empezar');

-- Una vez cada 7 días: gina ya la intentó hace 6 días.
reset role;
insert into public.quick_matches (owner_id, locale, player_count, daily_day, recovered_at, finished_at)
values ('00000000-0000-0000-0000-000000000009', 'es', 1, public.daily_today() - 2, now() - interval '6 days', now());
select pg_temp.as_user('9');
select is(public.get_daily() -> 'recovery', 'null'::jsonb, 'una recuperación hace 6 días: aún no se ofrece otra');
update public.quick_matches set recovered_at = now() - interval '7 days'
where owner_id = '00000000-0000-0000-0000-000000000009';
select isnt(public.get_daily() -> 'recovery', 'null'::jsonb, 'a los 7 días se vuelve a ofrecer');

-- Recuperar bien -----------------------------------------------------------------------------------------
select pg_temp.as_user('a');
select set_config('test.alice', public.start_recovery_match()::text, true);
select is((select number from public.daily_challenges where day = public.daily_today() - 1), 2,
  'si nadie jugó ayer, el reto de ayer se crea con su número');
select is(public.start_recovery_match()::text, current_setting('test.alice'), 'empezar otra vez retoma la misma');
select is((select daily_day from public.quick_matches where id = current_setting('test.alice')::uuid),
  public.daily_today() - 1, 'es una partida del reto de ayer');
select is(public.get_daily() #>> '{recovery,match,finished}', 'false', 'la recuperación en curso sale en get_daily');
select pg_temp.play(current_setting('test.alice')::uuid, 4);
select is(public.get_daily() #> '{recovery,saved}', 'true'::jsonb, 'con 4 aciertos, ayer cuenta...');
select is(public.get_daily() #>> '{streak,current}', '3', '...y la racha sigue: 3 días hasta ayer');
select ok(exists (select 1 from public.xp_events where quick_match_id = current_setting('test.alice')::uuid),
  'da XP como el reto');

-- No sale en el reto de hoy -----------------------------------------------------------------------------
select pg_temp.as_user('b');
select set_config('test.bob', public.start_daily_match()::text, true);
select pg_temp.play(current_setting('test.bob')::uuid, 7);
select is(public.get_daily() -> 'friends', '[]'::jsonb, 'la recuperación de un amigo no sale en "Tus amigos hoy"');
-- 9 más han terminado hoy con 0 puntos: 10 con bob. La recuperación de alice no cuenta: sería 9 de 11.
reset role;
insert into auth.users (id, email)
select format('00000000-0000-0000-0000-0000000001%s', lpad(i::text, 2, '0'))::uuid, format('p%s@test.local', i)
from generate_series(1, 9) as i;
insert into public.quick_matches (id, owner_id, locale, player_count, daily_day, finished_at)
select format('00000000-0000-0000-0000-0000000002%s', lpad(i::text, 2, '0'))::uuid,
  format('00000000-0000-0000-0000-0000000001%s', lpad(i::text, 2, '0'))::uuid, 'es', 1, public.daily_today(), now()
from generate_series(1, 9) as i;
insert into public.quick_match_rounds (match_id, position, question_id, answer_order, points)
select format('00000000-0000-0000-0000-0000000002%s', lpad(i::text, 2, '0'))::uuid, 0,
  (select id from public.questions where external_id = 'r-geography-easy'), '{1,2}', 0
from generate_series(1, 9) as i;
select pg_temp.as_user('b');
select is((public.get_daily() #>> '{match,betterThan}')::integer, 90,
  '"Mejor que el X %" solo cuenta el reto de hoy (9 de 10)');

-- Recuperar mal ------------------------------------------------------------------------------------------
select pg_temp.as_user('d');
select set_config('test.dave', public.start_recovery_match()::text, true);
select pg_temp.play(current_setting('test.dave')::uuid, 3);
select is(public.get_daily() #> '{recovery,saved}', 'false'::jsonb, 'con 3 aciertos, ayer no cuenta');
select is(public.get_daily() #>> '{streak,current}', '0', 'y la racha se rompe');
select ok(exists (select 1 from public.xp_events where quick_match_id = current_setting('test.dave')::uuid),
  'da XP aunque no salve la racha');
select is(public.get_daily() #>> '{recovery,match,correct}', '3', 'el intento sigue saliendo hoy con su resultado');

-- Salir a mitad: se cierra al volver ---------------------------------------------------------------------
select pg_temp.as_user('f');
select set_config('test.frank', public.start_recovery_match()::text, true);
select ok(not public.close_started_daily(), 'sin ninguna pregunta servida no se cierra');
select public.serve_quick_question(current_setting('test.frank')::uuid);
select ok(public.close_started_daily(), 'con una pregunta servida, al volver se cierra...');
select is(public.get_daily() #> '{recovery,saved}', 'false'::jsonb, '...como un intento fallido');

-- Empezó el reto de ayer y cambió el día: se sigue como recuperación -------------------------------------
reset role;
insert into public.quick_matches (id, owner_id, locale, player_count, daily_day)
values ('00000000-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-00000000000e', 'es', 1,
        public.daily_today() - 1);
insert into public.quick_match_rounds (match_id, position, question_id, answer_order, served_at, answered_at,
                                       chosen, is_correct, points)
select '00000000-0000-0000-0000-0000000000e1', (q.ord - 1)::smallint, q.id, '{1,2}',
  case when q.ord <= 2 then now() - interval '1 day' end,
  case when q.ord = 1 then now() - interval '1 day' end,
  case when q.ord = 1 then 0 end, case when q.ord = 1 then true end, case when q.ord = 1 then 15 end
from unnest((select question_ids from public.daily_challenges where day = public.daily_today() - 1))
  with ordinality as q (id, ord);
select pg_temp.as_user('e');
select is(public.start_recovery_match()::text, '00000000-0000-0000-0000-0000000000e1',
  'sigue la misma partida de ayer');
select is(
  (select array_agg(row(is_correct, points)::text order by position) from public.quick_match_rounds
   where match_id = '00000000-0000-0000-0000-0000000000e1' and answered_at is not null),
  array['(t,15)', '(f,0)'], 'lo respondido se queda y la que quedó en pantalla cuenta como fallada');
select ok(not public.close_started_daily(), 'lo servido ayer no la cierra al volver');

-- La recuperación de ayer ya no sigue -------------------------------------------------------------------
reset role;
insert into public.quick_matches (id, owner_id, locale, player_count, daily_day, recovered_at)
values ('00000000-0000-0000-0000-0000000000f8', '00000000-0000-0000-0000-000000000008', 'es', 1,
        public.daily_today() - 2, now() - interval '1 day');
insert into public.quick_match_rounds (match_id, position, question_id, answer_order)
select '00000000-0000-0000-0000-0000000000f8', 0, id, '{1,2}' from public.questions where external_id = 'r-geography-easy';
select pg_temp.as_user('8');
select throws_like($$ select public.serve_quick_question('00000000-0000-0000-0000-0000000000f8') $$,
  'reto caducado', 'solo hasta las 00:00: la recuperación de ayer no sigue hoy');

select * from finish();
rollback;
