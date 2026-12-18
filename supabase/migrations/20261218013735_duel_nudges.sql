-- Fase 5: dar un toque al rival en el duelo por turnos cuando le toca a él: le llega un aviso (dentro de la web y
-- push), como mucho uno cada 12 h por duelo y jugador. Si el rival tiene los toques apagados, no le llega nada y
-- quien lo da no se entera.

create table public.duel_nudges (
  duel_id uuid not null references public.duels (id) on delete cascade,
  sender_id uuid not null references auth.users (id) on delete cascade,
  sent_at timestamptz not null default now(),
  primary key (duel_id, sender_id)
);

alter table public.duel_nudges enable row level security;
revoke all on public.duel_nudges from anon, authenticated;

alter table public.notifications drop constraint notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in ('friend_request', 'friend_accepted', 'duel_turn', 'duel_finished', 'duel_deadline', 'live_invite',
                  'duel_nudge'));

-- El toque también va por push.
drop trigger notifications_send_push on public.notifications;
create trigger notifications_send_push
  after insert on public.notifications
  for each row
  when (new.kind in ('duel_turn', 'duel_deadline', 'duel_nudge'))
  execute function public.send_push();

-- Segundos hasta poder dar otro toque (0: ya); null si no se puede (duelo terminado o te toca a ti).
create function public.duel_nudge_wait(d public.duels, uid uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when d.status = 'active' and uid <> case when d.turn_number % 2 = 1 then d.challenger_id else d.opponent_id end
    then greatest(0, ceil(extract(epoch from (
      select n.sent_at + interval '12 hours' - now() from public.duel_nudges as n
      where n.duel_id = d.id and n.sender_id = uid
    )))::integer)
  end;
$$;

-- Devuelve los segundos hasta poder dar el siguiente.
create function public.nudge_duel(duel_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  uid uuid := public.current_player_id();
  d public.duels;
  rival uuid;
  wait integer;
begin
  perform public.expire_duels(uid);
  select * into d from public.duels where id = nudge_duel.duel_id and uid in (challenger_id, opponent_id);
  if not found then
    raise exception 'duelo no encontrado' using errcode = 'no_data_found';
  end if;
  wait := public.duel_nudge_wait(d, uid);
  if wait is null then
    raise exception 'no esperas a tu rival' using errcode = 'P0001', hint = 'not_waiting';
  elsif wait > 0 then
    raise exception 'ya has dado un toque' using errcode = 'P0001', hint = 'nudge_too_soon';
  end if;

  insert into public.duel_nudges (duel_id, sender_id) values (d.id, uid)
  on conflict (duel_id, sender_id) do update set sent_at = excluded.sent_at;
  rival := case when uid = d.challenger_id then d.opponent_id else d.challenger_id end;
  if not coalesce((select 'nudges' = any(muted_notices) from public.profiles where id = rival), false) then
    perform public.notify(rival, 'duel_nudge', uid, d.id);
  end if;
  return 12 * 3600;
end;
$$;

-- Más 'nudgeIn' (duel_nudge_wait). Resto igual que en answer_marks.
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
    'nudgeIn', public.duel_nudge_wait(d, uid),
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

revoke execute on function public.duel_nudge_wait(public.duels, uuid) from public, anon, authenticated;
revoke execute on function public.nudge_duel(uuid) from public, anon;
grant execute on function public.nudge_duel(uuid) to authenticated;
