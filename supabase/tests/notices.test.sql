-- Avisos push: tipos que se pueden apagar, toques en el duelo y avisos del ajolote. Se ejecuta con `pnpm db:test`;
-- todo se deshace al final. Los push se comprueban en la cola de pg_net (se envían al confirmar la transacción).
begin;
select plan(27);

-- Fixtures (como postgres) -------------------------------------------------------------------------
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-00000000000a', 'alice@test.local'),
  ('00000000-0000-0000-0000-00000000000b', 'bob@test.local');
insert into public.profiles (id, username, avatar_id, locale, terms_version) values
  ('00000000-0000-0000-0000-00000000000a', 'alice', 'axolotl-pink', 'es', 1),
  ('00000000-0000-0000-0000-00000000000b', 'bob', 'axolotl-gold', 'en', 1);
insert into public.push_subscriptions (endpoint, user_id, p256dh, auth) values
  ('https://push.test/a', '00000000-0000-0000-0000-00000000000a', 'key', 'auth'),
  ('https://push.test/b', '00000000-0000-0000-0000-00000000000b', 'key', 'auth');
delete from vault.secrets where name in ('push_function_url', 'push_webhook_secret');
select vault.create_secret('https://push.test/function', 'push_function_url');
select vault.create_secret('secret', 'push_webhook_secret');

create temporary table sent_before as select coalesce(max(id), 0) as id from net.http_request_queue;
create function pg_temp.sent() returns setof jsonb language sql as $$
  select convert_from(body, 'utf8')::jsonb from net.http_request_queue
  where id > (select id from sent_before) order by id;
$$;

-- Tipos apagados ---------------------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-00000000000a","role":"authenticated"}', true);

select lives_ok(
  $$ update public.profiles set muted_notices = '{duels, daily}' where id = '00000000-0000-0000-0000-00000000000a' $$,
  'cada uno apaga sus tipos de aviso'
);
select throws_like(
  $$ update public.profiles set muted_notices = '{spam}' where id = '00000000-0000-0000-0000-00000000000a' $$,
  '%muted_notices_check%', 'solo tipos conocidos'
);

reset role;
select public.notify('00000000-0000-0000-0000-00000000000a', 'duel_turn', '00000000-0000-0000-0000-00000000000b');
select public.notify('00000000-0000-0000-0000-00000000000b', 'duel_turn', '00000000-0000-0000-0000-00000000000a');

select is(
  (select count(*)::integer from pg_temp.sent()), 1, 'el turno de duelo no llega a quien apagó los de duelo'
);
select is(
  (select s ->> 'userId' from pg_temp.sent() as s), '00000000-0000-0000-0000-00000000000b',
  'pero sí a quien los tiene encendidos'
);
select is(
  (select s - 'userId' - 'duelId' from pg_temp.sent() as s),
  '{"kind": "duel_turn", "actorName": "alice", "locale": "en"}'::jsonb,
  'con el tipo, quien lo provoca y su idioma'
);

-- Toques en el duelo ---------------------------------------------------------------------------------
-- Turno 1: le toca a alice (quien reta); bob la espera.
insert into public.duels (id, challenger_id, opponent_id, difficulty) values
  ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-00000000000a',
   '00000000-0000-0000-0000-00000000000b', 'easy');

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-00000000000a","role":"authenticated"}', true);
select throws_ok(
  $$ select public.nudge_duel('00000000-0000-0000-0000-0000000000d1') $$,
  'P0001', 'no esperas a tu rival', 'no puedes dar un toque cuando te toca a ti'
);
select is(public.get_duel('00000000-0000-0000-0000-0000000000d1') -> 'nudgeIn', 'null'::jsonb, 'ni se te ofrece');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-00000000000b","role":"authenticated"}', true);
select is((public.get_duel('00000000-0000-0000-0000-0000000000d1') ->> 'nudgeIn')::integer, 0, 'quien espera puede dar un toque');
select is(public.nudge_duel('00000000-0000-0000-0000-0000000000d1'), 43200, 'bob da un toque');
select throws_ok(
  $$ select public.nudge_duel('00000000-0000-0000-0000-0000000000d1') $$,
  'P0001', 'ya has dado un toque', 'como mucho uno cada 12 h'
);
select ok(
  (public.get_duel('00000000-0000-0000-0000-0000000000d1') ->> 'nudgeIn')::integer between 43000 and 43200,
  'y sabe cuánto le falta para el siguiente'
);
select throws_ok('select * from public.duel_nudges', '42501', null, 'el cliente no lee los toques');

reset role;
select is(
  (select array_agg(kind || ':' || actor_name) from public.notifications
   where user_id = '00000000-0000-0000-0000-00000000000a' and duel_id = '00000000-0000-0000-0000-0000000000d1'),
  array['duel_nudge:bob'], 'a alice le llega el toque de bob'
);
select is(
  (select s ->> 'kind' from pg_temp.sent() as s where s ->> 'userId' = '00000000-0000-0000-0000-00000000000a'),
  'duel_nudge', 'también por push, aunque haya apagado los de duelo'
);

-- 13 h después, con los toques apagados: bob puede darlo, pero a alice no le llega.
update public.duel_nudges set sent_at = now() - interval '13 hours';
update public.profiles set muted_notices = '{nudges}' where id = '00000000-0000-0000-0000-00000000000a';
set local role authenticated;
select lives_ok($$ select public.nudge_duel('00000000-0000-0000-0000-0000000000d1') $$, 'pasadas 12 h, otro toque');
reset role;
select is(
  (select count(*)::integer from public.notifications
   where user_id = '00000000-0000-0000-0000-00000000000a' and kind = 'duel_nudge'),
  1, 'a quien apagó los toques no le llega nada'
);

-- Avisos del ajolote ---------------------------------------------------------------------------------------
-- alice: racha de 2 días (anteayer y ayer). bob: sin racha, jugó hace 2 días. carol: sin racha ni partidas.
-- dave: racha, pero la tiene apagada. erin y frank, amigos de dave, terminan hoy el reto con 10 y 50 puntos.
update public.profiles set muted_notices = '{}';
insert into auth.users (id, email)
select format('00000000-0000-0000-0000-00000000000%s', c)::uuid, c || '@test.local' from unnest(array['c', 'd', 'e', 'f']) as c;
insert into public.profiles (id, username, avatar_id, locale, terms_version, muted_notices)
select format('00000000-0000-0000-0000-00000000000%s', c)::uuid, 'player_' || c, 'axolotl-pink', 'es', 1,
  case c when 'd' then '{streak}'::text[] else '{}' end
from unnest(array['c', 'd', 'e', 'f']) as c;
insert into public.push_subscriptions (endpoint, user_id, p256dh, auth)
select 'https://push.test/' || c, format('00000000-0000-0000-0000-00000000000%s', c)::uuid, 'key', 'auth'
from unnest(array['c', 'd', 'e', 'f']) as c;
insert into public.friendships (requester_id, addressee_id, status) values
  ('00000000-0000-0000-0000-00000000000d', '00000000-0000-0000-0000-00000000000e', 'accepted'),
  ('00000000-0000-0000-0000-00000000000f', '00000000-0000-0000-0000-00000000000d', 'accepted');
insert into public.streak_days (player_id, day) values
  ('00000000-0000-0000-0000-00000000000a', public.daily_today() - 2),
  ('00000000-0000-0000-0000-00000000000a', public.daily_today() - 1),
  ('00000000-0000-0000-0000-00000000000d', public.daily_today() - 1),
  ('00000000-0000-0000-0000-00000000000e', public.daily_today()),
  ('00000000-0000-0000-0000-00000000000f', public.daily_today());

select public.import_questions(jsonb_build_array(jsonb_build_object(
  'externalId', 'notice-q', 'category', 'geography', 'difficulty', 'easy', 'status', 'approved', 'source', 'manual',
  'translations', jsonb_build_object(
    'es', jsonb_build_object('prompt', '¿?', 'correct', 'Sí', 'wrong', jsonb_build_array('No')),
    'en', jsonb_build_object('prompt', '?', 'correct', 'Yes', 'wrong', jsonb_build_array('No'))))));
insert into public.daily_challenges (day, number, question_ids)
select public.daily_today() - o, 9000 + o, array_fill((select id from public.questions where external_id = 'notice-q'), array[7])
from unnest(array[0, 3]) as o
on conflict do nothing;
insert into public.quick_matches (id, owner_id, locale, player_count, daily_day, finished_at) values
  ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-00000000000b', 'es', 1, public.daily_today() - 3, now() - interval '2 days'),
  ('00000000-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-00000000000e', 'es', 1, public.daily_today(), now()),
  ('00000000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-00000000000f', 'es', 1, public.daily_today(), now()),
  ('00000000-0000-0000-0000-0000000000d2', '00000000-0000-0000-0000-00000000000d', 'es', 1, public.daily_today(), now());
insert into public.quick_match_rounds (match_id, position, question_id, answer_order, points, served_at)
select m.id, 0, (select id from public.questions where external_id = 'notice-q'), '{1,2}', m.points, now() - interval '2 days'
from (values ('00000000-0000-0000-0000-0000000000b1'::uuid, 0), ('00000000-0000-0000-0000-0000000000e1', 10),
             ('00000000-0000-0000-0000-0000000000f1', 50), ('00000000-0000-0000-0000-0000000000d2', 30)) as m (id, points);

create function pg_temp.at_hour(t time) returns timestamptz language sql as $$
  select (public.daily_today() + t) at time zone 'Europe/Madrid';
$$;
create function pg_temp.ajolote(player text) returns setof jsonb language sql as $$
  select s - 'userId' from pg_temp.sent() as s
  where s ->> 'userId' = format('00000000-0000-0000-0000-00000000000%s', player)
    and s ->> 'kind' in ('daily_available', 'streak_danger', 'friend_beat');
$$;

select is(public.send_daily_reminders(pg_temp.at_hour('10:30')), 0, 'antes de las 11:00 no se avisa del reto');
select is(public.send_daily_reminders(pg_temp.at_hour('11:05')), 1, 'a las 11:00, uno');
select is(
  (select array_agg(s) from pg_temp.ajolote('b') as s), array['{"kind": "daily_available", "locale": "en"}'::jsonb],
  'el reto disponible, a quien no tiene racha y ha jugado esta semana'
);
select is(public.send_daily_reminders(pg_temp.at_hour('11:20')), 0, 'y no se repite');
select is(public.send_daily_reminders(pg_temp.at_hour('20:05')), 1, 'a las 20:00, uno');
select is(
  (select array_agg(s) from pg_temp.ajolote('a') as s), array['{"kind": "streak_danger", "days": 2, "locale": "es"}'::jsonb],
  'racha en peligro, con sus días, a quien jugó ayer (no a quien la apagó ni a quien ya recibió otro hoy)'
);

-- dave ha terminado el reto de hoy con 30 puntos: supera a erin (10), no a frank (50). (El trigger llama a
-- send_friend_beat con la hora real; aquí se llama con una fija.)
select is(
  public.send_friend_beat((select m from public.quick_matches as m where id = '00000000-0000-0000-0000-0000000000d2'),
    pg_temp.at_hour('22:10')),
  0, 'después de las 22:00 no se avisa de que te han superado'
);
select is(
  public.send_friend_beat((select m from public.quick_matches as m where id = '00000000-0000-0000-0000-0000000000d2'),
    pg_temp.at_hour('18:00')),
  1, 'antes, sí'
);
select is(
  (select array_agg(s) from pg_temp.ajolote('e') as s),
  array['{"kind": "friend_beat", "actorName": "player_d", "locale": "es"}'::jsonb],
  'a erin le llega que dave la ha superado'
);
select is((select count(*)::integer from pg_temp.ajolote('f')), 0, 'a frank, que tiene más puntos, no');

set local role authenticated;
select throws_ok('select * from public.ajolote_notices', '42501', null, 'el cliente no lee los avisos del ajolote');
reset role;

select * from finish();
rollback;
