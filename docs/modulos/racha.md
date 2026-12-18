# Racha diaria

Días seguidos en que el jugador termina el [reto diario](reto-diario.md). Cada día que cuenta se guarda en `streak_days`; la racha actual y la mejor se calculan al vuelo. Vive en la migración [`streak_days`](../../supabase/migrations/20261218002334_streak_days.sql). Las reglas aprobadas están en [CLAUDE.md](../../CLAUDE.md) ("Racha aprobada (2026-12-18)").

## Reglas

| Regla | Valor |
| --- | --- |
| Qué cuenta | Terminar el reto diario de ese día, también el que se cierra solo al dejarlo a medias (`close_started_daily`). Una rápida no cuenta |
| Día | El de España, como el reto (`daily_today()`): cambia a las 00:00 |
| Racha actual | Días seguidos que cuentan acabando hoy o, si hoy aún no cuenta, ayer: hasta las 00:00 la racha de ayer sigue viva. Sin hoy ni ayer, es 0 |
| Mejor racha | La serie de días seguidos más larga del historial |
| Historial | Cuentan también los retos terminados antes de existir la racha |

## Base de datos

### `streak_days`

| Columna | Tipo | Notas |
| --- | --- | --- |
| `player_id` | `uuid` | FK a `auth.users`, `on delete cascade`. PK junto con `day` |
| `day` | `date` | Día del reto (hora de España) |

- **Escribe**: solo el trigger `quick_matches_streak_day` (y el relleno de la migración).
- **Permisos**: RLS activada sin políticas y `revoke all` a `anon` y `authenticated`; el cliente no la lee (lo prueba el test). Patrón común en [base-de-datos.md](base-de-datos.md).
- **Relleno**: la migración inserta un día por cada partida del reto ya terminada (`daily_day` no nulo y `finished_at` no nulo). Solo añade filas.

### Trigger y funciones

Todas con `search_path = ''` y sin `execute` para el cliente.

| Función | Argumentos | Devuelve | Qué hace |
| --- | --- | --- | --- |
| `daily_streak_day()` (trigger `quick_matches_streak_day`) | — | trigger | `after update of finished_at` en `quick_matches`, cuando pasa de nulo a fecha en una partida del reto: inserta `(owner_id, daily_day)` (`on conflict do nothing`). `security definer` |
| `streak_counts(a, b, d)` | `uuid`, `uuid`, `date` | `boolean` | Si el día `d` cuenta para `a` y, si `b` no es nulo, también para `b` |
| `streak_current(a, b default null)` | `uuid`, `uuid` | `integer` | Racha actual. Empieza en hoy si cuenta o, si no, en ayer, y recorre hacia atrás día a día con la clave primaria (consulta recursiva): cuesta lo que dura la racha. Con `b`, días que cuentan para los dos |
| `streak_best(player)` | `uuid` | `integer` | Mejor racha: huecos e islas (`day - row_number()`) sobre todos los días del jugador |

## Tests

- pgTAP [streak.test.sql](../../supabase/tests/streak.test.sql) (`pnpm db:test`, 11 comprobaciones): todo reto terminado tiene su día (el relleno; en una BD vacía, como la del CI, no hay nada que comprobar); el reto cerrado al salir cuenta y una rápida no; días seguidos hasta hoy; hoy pendiente (la de ayer sigue viva); un hueco corta la racha; sin hoy ni ayer es 0; la mejor racha es la isla más larga y 0 sin días; el cliente no lee `streak_days` ni llama a `streak_current`.

## Detalles a tener en cuenta

- **Medianoche en mitad del reto.** Si la séptima pregunta se sirve antes de las 00:00 y se responde después, el reto termina con su `daily_day` de ayer: cuenta ayer, no hoy ([reto-diario.md](reto-diario.md)).
- **Partidas incompletas.** Un reto de un día pasado que nunca se terminó no cuenta.
- **No se borran días.** Nada borra filas de `streak_days` salvo el borrado de cuenta (cascada).
