-- Continuar desde la portada una rápida a medias (solitario o local). Se ofrece solo la rápida más reciente de la
-- cuenta (los retos diarios no cuentan) si sigue sin terminar y empezó hace menos de 24 h. Empezar otra la descarta
-- sin tocar nada: deja de ser la más reciente. Devuelve lo mismo que get_quick_match, o null.
create function public.open_quick_match()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select public.get_quick_match(m.id)
  from (
    select id, finished_at, created_at from public.quick_matches
    where owner_id = (select auth.uid()) and daily_day is null
    order by created_at desc
    limit 1
  ) as m
  where m.finished_at is null and m.created_at > now() - interval '24 hours';
$$;

revoke execute on function public.open_quick_match() from public, anon;
grant execute on function public.open_quick_match() to authenticated;
