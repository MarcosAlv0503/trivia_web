-- Avisos push: tipos que se pueden apagar, toques en el duelo y avisos del ajolote. Se ejecuta con `pnpm db:test`;
-- todo se deshace al final. Los push se comprueban en la cola de pg_net (se envían al confirmar la transacción).
begin;
select plan(5);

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

select * from finish();
rollback;
