-- Fase 5: cada tipo de aviso push se puede desactivar en el perfil (por cuenta, todos encendidos por defecto).
-- El envío pasa a una función común, push_to, que usarán también los avisos que no son filas de notifications.

-- Tipos apagados: duels (turno y plazo), nudges (toques), daily (reto disponible), streak (racha en peligro) y
-- friends (un amigo te ha superado en el reto).
alter table public.profiles add column muted_notices text[] not null default '{}'
  check (muted_notices <@ array['duels', 'nudges', 'daily', 'streak', 'friends']);
grant update (muted_notices) on public.profiles to authenticated;

-- Envía un push a los dispositivos de un jugador: la carga (sin userId) llega tal cual al service worker, con el
-- idioma del perfil. Sin los secretos del Vault o sin dispositivos, no hace nada.
create function public.push_to(target uuid, payload jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  function_url text := (select decrypted_secret from vault.decrypted_secrets where name = 'push_function_url');
  webhook_secret text := (select decrypted_secret from vault.decrypted_secrets where name = 'push_webhook_secret');
begin
  if function_url is null or webhook_secret is null
     or not exists (select 1 from public.push_subscriptions where user_id = target) then
    return;
  end if;
  perform net.http_post(
    url := function_url,
    body := payload || jsonb_build_object(
      'userId', target,
      'locale', (select locale from public.profiles where id = target)
    ),
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || webhook_secret)
  );
end;
$$;

-- Igual que en push_notifications, con push_to y sin enviar los de duelo a quien los ha apagado.
create or replace function public.send_push()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.kind in ('duel_turn', 'duel_deadline')
     and (select 'duels' = any(muted_notices) from public.profiles where id = new.user_id) then
    return new;
  end if;
  perform public.push_to(new.user_id, jsonb_build_object(
    'kind', new.kind,
    'actorName', new.actor_name,
    'duelId', new.duel_id
  ));
  return new;
end;
$$;

revoke execute on function public.push_to(uuid, jsonb) from public, anon, authenticated;
