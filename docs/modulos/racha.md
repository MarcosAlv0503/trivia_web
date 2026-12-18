# Racha diaria

Días seguidos en que el jugador termina el [reto diario](reto-diario.md). Cada día que cuenta se guarda en `streak_days`; la racha actual y la mejor se calculan al vuelo. Vive en las migraciones [`streak_days`](../../supabase/migrations/20261218002334_streak_days.sql) y [`streak_recovery`](../../supabase/migrations/20261218003118_streak_recovery.sql); la racha compartida, en [`shared_streak`](../../supabase/migrations/20261218003642_shared_streak.sql). Las reglas aprobadas están en [CLAUDE.md](../../CLAUDE.md) ("Racha aprobada (2026-12-18)").

Avisos push de "racha en peligro" (20:00, si contó ayer y hoy aún no): [avisos-pwa-y-push.md](avisos-pwa-y-push.md#avisos-del-ajolote).

## Reglas

| Regla | Valor |
| --- | --- |
| Qué cuenta | Terminar el reto diario de ese día, también el que se cierra solo al dejarlo a medias (`close_started_daily`). Una rápida no cuenta |
| Día | El de España, como el reto (`daily_today()`): cambia a las 00:00 |
| Racha actual | Días seguidos que cuentan acabando hoy o, si hoy aún no cuenta, ayer: hasta las 00:00 la racha de ayer sigue viva. Sin hoy ni ayer, es 0 |
| Mejor racha | La serie de días seguidos más larga del historial |
| Historial | Cuentan también los retos terminados antes de existir la racha |
| Recuperación | Si ayer no contó (solo un día) y anteayer sí, hoy hasta las 00:00 se puede jugar el reto de ayer. Con 4 aciertos o más, ayer cuenta; con menos, no (la racha se rompe). Una vez cada 7 días, salga bien o mal: no se ofrece si hubo otro intento en los 6 días anteriores ni si ya se ha intentado hoy |
| Recuperación y el reto de hoy | Son independientes: para seguir sumando también hay que hacer el de hoy. Se puede recuperar antes o después de jugar el de hoy |
| Recuperación sin salida | Como el reto: si se deja a medias, al volver se cierra con lo que lleve (la pregunta en pantalla cuenta como fallada) y el intento queda gastado |
| Racha compartida | Automática con cada amigo aceptado: días seguidos en que cuentan los dos (también los recuperados), hasta hoy o, si hoy aún falta alguno, ayer. La lista de amigos la enseña a partir de 2 días |
| Lo que da la recuperación | XP como el reto y cuenta en las estadísticas. No sale en "Tus amigos hoy" ni en el "Mejor que el X %", que solo miran el reto de hoy |

## Recuperación

1. **Se ofrece** si `streak_recoverable(jugador)`: ayer no cuenta, anteayer sí y no hay ninguna partida con `recovered_at` cuyo día (de España) sea posterior a hoy menos 7.
2. **`start_recovery_match()`**:
   1. Si ya la ha empezado hoy, devuelve esa partida.
   2. Si no se ofrece, falla con `recovery_unavailable`.
   3. Obtiene el reto de ayer con `ensure_daily_challenge(ayer)`. Si nadie lo jugó, no existía y se crea ahora (mismas reglas de elección; el número sale de `día - primer día + 1`, y como anteayer hubo reto nunca se crea uno anterior al primero).
   4. Si el jugador empezó ayer el reto y cambió el día sin terminarlo, sigue **esa misma partida** (hay un solo intento por jugador y día de reto): le pone `recovered_at`, lo ya respondido se queda y la pregunta que quedó servida cuenta como fallada, como al salir. Si era la última, la partida termina en ese momento.
   5. Si no, crea una partida del reto de ayer (`daily_day = ayer`) con `recovered_at = ahora`, como `start_daily_match`.
3. **Jugar**: es una partida del reto. `serve_quick_question` la deja seguir mientras `recovered_at` sea de hoy; a partir de las 00:00, `daily_expired`.
4. **Salir**: `close_started_daily` cierra también la recuperación de hoy si tiene alguna pregunta servida desde que empezó (`served_at >= recovered_at`; lo servido ayer no cuenta).
5. **Terminar**: el trigger `quick_matches_streak_day` apunta ayer solo si la partida tiene 4 aciertos o más. La XP y las estadísticas salen de los triggers de siempre.

### `get_daily`

Además de lo del reto ([reto-diario.md](reto-diario.md)) devuelve:

```text
streak:   { current, best, today }      today = si hoy ya cuenta
recovery: null o { number, days, match, saved }
```

- `recovery` sale si hoy se ofrece o si ya se ha intentado hoy. `number` es el del reto de ayer; `days`, la racha que se salva (la que acaba anteayer); `match`, `null` sin empezar o la partida (`score`, `correct`, `rounds`, `id`, `finished`, `xp`, como `match` del reto pero sin `betterThan`); `saved`, `null` hasta terminarla y después si ayer cuenta.

## Racha compartida

`list_friends` ([vigente](../../supabase/migrations/20261218003642_shared_streak.sql)) añade a cada amigo aceptado `streak: { days, today }` (`today` = si hoy ya cuentan los dos); en las solicitudes es `null`. La calcula para todos los amigos en una sola consulta:

1. Mi racha actual, una vez (`my_run`): del día `since` al `last` (hoy, o ayer si hoy aún no cuento).
2. La compartida nunca es más larga que la mía, y dentro de ese tramo todos los días cuentan para mí: los días compartidos con cada amigo son sus días entre `since` y `last` (un recorrido por rango de la clave primaria por amigo).
3. En los días de cada amigo, de más reciente a más antiguo, el n-ésimo es de la racha si es `primero - (n - 1)`; si el primero es anterior a ayer, no hay racha.

Rendimiento medido en local: 50 amigos con 30 días compartidos, unos 12 ms; el caso extremo de 200 amigos con un año entero compartido, unos 140 ms. `current_player_id()` y `daily_today()` van entre paréntesis o en `my_run` para que se calculen una vez: no se expanden en línea, y en una fila por día costaban casi 1 s en el caso extremo.

## Reglas de cliente

Las fases del icono, desde cuántos días se ve la racha compartida y el espejo de los 4 aciertos están en [`game-core/src/streak.ts`](../../packages/game-core/src/streak.ts) ([game-core.md](game-core.md)).

## Interfaz

- [`StreakIcon`](../../apps/web/src/components/streak-icon.tsx): icono de cada fase y su variante apagada ([sistema-visual.md](sistema-visual.md)).
- [`StreakSticker`](../../apps/web/src/features/streak/streak-sticker.tsx): pegatina con la transformación de fase y los sonidos `streak` y `streakUp`.
- [`StreakCount`](../../apps/web/src/features/streak/streak-count.tsx): icono y "N días" (con "Racha:" solo para lectores de pantalla). Apagado si hoy aún no cuenta o es 0 (gota gris y "0 días").
- Muestrario en `/dev/ui` > "Racha: iconos y pegatina".

| Dónde | Qué se ve |
| --- | --- |
| Portada, tarjeta del reto ([daily-card.tsx](../../apps/web/src/features/daily/daily-card.tsx)) | `StreakCount` en la cabecera. Si `recovery` y su partida no está terminada: bloque con la gota gris de la racha en juego, "¡Salva tu racha de N días!", "Ayer no jugaste. Juega hoy el reto de ayer (#N): con 4 aciertos o más, tu racha sigue. Es tu intento de esta semana." y "Salvar mi racha" (server action `startRecovery`, a `/daily/recover`) |
| `/daily` al terminar el reto | Pegatina "¡Racha de N días!" a los 1,8 s, de `N - 1` a `N` (con transformación si sube de fase), una vez por dispositivo (`useOutcomeOnce("daily:<id>")`) |
| `/daily/recover` ([page.tsx](../../apps/web/src/app/daily/recover/page.tsx)) | Sin terminar, `QuickGame` en modo `daily` (sin salida; al terminar refresca la página). Terminada, [RecoveryResults](../../apps/web/src/features/daily/recovery-results.tsx): "Reto diario #N" (el de ayer), ajolote de fiesta y "¡Racha salvada!" o agotado y "Racha rota" con "Necesitabas 4 aciertos. Empieza otra hoy.", cuadritos, aciertos y puntos, XP, y si se salvó la pegatina de la racha (de la racha salvada a la actual; una vez por dispositivo, `recovery:<id>`). Sin amigos ni compartir. Botón "Inicio" |
| Perfil | "Racha actual" y "Mejor racha" ([perfil.md](perfil.md)) |
| Amigos | Racha compartida junto al nombre desde 2 días: icono (apagado si hoy aún no contáis los dos) y número; "Racha compartida: N días" para lectores de pantalla y como `title` |

Textos en el espacio `Streak` de `messages/{es,en}.json` (aprobados el 2026-12-18).

## Base de datos

### `streak_days`

| Columna | Tipo | Notas |
| --- | --- | --- |
| `player_id` | `uuid` | FK a `auth.users`, `on delete cascade`. PK junto con `day` |
| `day` | `date` | Día del reto (hora de España) |

`quick_matches.recovered_at` (`timestamptz`, [streak_recovery](../../supabase/migrations/20261218003118_streak_recovery.sql)): cuándo empezó la recuperación; `null` en el reto normal y en la rápida. Check `quick_matches_recovery_check` (solo en partidas del reto) e índice parcial `quick_matches_recovery_idx (owner_id, recovered_at) where recovered_at is not null` para la regla de los 7 días.

- **Escribe**: solo el trigger `quick_matches_streak_day` (y el relleno de la migración).
- **Permisos**: RLS activada sin políticas y `revoke all` a `anon` y `authenticated`; el cliente no la lee (lo prueba el test). Patrón común en [base-de-datos.md](base-de-datos.md).
- **Relleno**: la migración inserta un día por cada partida del reto ya terminada (`daily_day` no nulo y `finished_at` no nulo). Solo añade filas.

### Trigger y funciones

Todas con `search_path = ''` y, salvo `start_recovery_match`, sin `execute` para el cliente.

| Función | Argumentos | Devuelve | Qué hace |
| --- | --- | --- | --- |
| `daily_streak_day()` (trigger `quick_matches_streak_day`) | — | trigger | `after update of finished_at` en `quick_matches`, cuando pasa de nulo a fecha en una partida del reto: inserta `(owner_id, daily_day)` (`on conflict do nothing`); si es una recuperación, solo con 4 aciertos o más. `security definer`. Vigente en `streak_recovery` |
| `streak_counts(a, b, d)` | `uuid`, `uuid`, `date` | `boolean` | Si el día `d` cuenta para `a` y, si `b` no es nulo, también para `b` |
| `streak_run(a, b, last)` | `uuid`, `uuid`, `date` | `integer` | Días seguidos que cuentan acabando en `last`, recorriendo hacia atrás día a día con la clave primaria (consulta recursiva): cuesta lo que dura la racha. Con `b`, días que cuentan para los dos |
| `streak_current(a, b default null)` | `uuid`, `uuid` | `integer` | Racha actual: `streak_run` desde hoy si cuenta o, si no, desde ayer. Vigente en `streak_recovery` |
| `streak_best(player)` | `uuid` | `integer` | Mejor racha: huecos e islas (`day - row_number()`) sobre todos los días del jugador |
| `streak_recoverable(player)` | `uuid` | `boolean` | Si hoy se le ofrece recuperar ayer |
| `ensure_daily_challenge(challenge_day)` | `date` | fila de `daily_challenges` | El reto de ese día, creándolo si no existe. `ensure_daily_challenge()` llama a esta con hoy. `security definer` |
| `start_recovery_match()` | ninguno | `uuid` | Empieza o retoma la recuperación (ver arriba). `security definer`; `execute` para `authenticated` |

## Tests

- pgTAP [streak.test.sql](../../supabase/tests/streak.test.sql) (`pnpm db:test`, 15 comprobaciones): todo reto terminado tiene su día (el relleno; en una BD vacía, como la del CI, no hay nada que comprobar); el reto cerrado al salir cuenta y una rápida no; días seguidos hasta hoy; hoy pendiente (la de ayer sigue viva); un hueco corta la racha; sin hoy ni ayer es 0; la mejor racha es la isla más larga y 0 sin días; racha compartida (días seguidos de los dos hasta hoy; si hoy falta uno sigue viva hasta las 00:00; no pasa de la racha propia; las solicitudes no tienen); el cliente no lee `streak_days` ni llama a `streak_current`.

- pgTAP [streak_recovery.test.sql](../../supabase/tests/streak_recovery.test.sql) (27): se ofrece solo si ayer no cuenta y anteayer sí, y no si hubo un intento hace 6 días (sí a los 7); sin oferta no se puede empezar; si nadie jugó ayer, el reto de ayer se crea con su número; empezar dos veces retoma la misma; con 4 aciertos ayer cuenta y la racha sigue, con 3 se rompe, y en los dos casos da XP y sigue saliendo en `get_daily` con su resultado; la recuperación de un amigo no sale en "Tus amigos hoy" ni cuenta en el "Mejor que el X %"; salir a mitad la cierra como intento fallido (sin nada servido, no); el reto de ayer empezado se sigue como recuperación (lo respondido se queda, la que quedó en pantalla cuenta como fallada y lo servido ayer no la cierra); la recuperación de ayer no sigue hoy.

## Detalles a tener en cuenta

- **Medianoche en mitad del reto.** Si la séptima pregunta se sirve antes de las 00:00 y se responde después, el reto termina con su `daily_day` de ayer: cuenta ayer, no hoy ([reto-diario.md](reto-diario.md)).
- **Partidas incompletas.** Un reto de un día pasado que nunca se terminó no cuenta.
- **La recuperación de quien empezó ayer.** Al seguir su partida de ayer, las respuestas ya dadas cuentan para los 4 aciertos y las vio con el reloj del día anterior.
- **Buscar las respuestas.** El reto de ayer ya se ha jugado y sus respuestas pueden circular. Está asumido (CLAUDE.md): solo salva la racha propia y no sale en las listas del día.
- **No se borran días.** Nada borra filas de `streak_days` salvo el borrado de cuenta (cascada).
