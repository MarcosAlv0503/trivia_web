---
name: next-step
description: Analiza el estado del proyecto, decide cuál es el siguiente paso de la hoja de ruta, resuelve con el usuario las decisiones de diseño y genera un prompt para desarrollarlo en otra sesión. No escribe código.
argument-hint: "[tarea o área en la que centrarse (opcional)]"
disable-model-invocation: true
---

Prepara el siguiente paso de desarrollo. Esta sesión solo analiza, decide y redacta: **no implementes nada**. Enfoque pedido (opcional): `$ARGUMENTS`.

1. **Estado.** Lee la "Hoja de ruta" y "Estado y pendientes" de `CLAUDE.md`. Mira `git log --oneline -20` y `git status`, por si hay trabajo a medias o sin commit. Las tareas pendientes que dependen del usuario (probar, configurar, contenido) ya las tiene en cuenta: no las propongas como siguiente paso salvo que bloqueen.
2. **Siguiente paso.** Elige la primera tarea sin hacer de la fase actual, en el orden de la hoja de ruta (o la que indique `$ARGUMENTS`). No adelantes fases. Si algo del estado lo desaconseja (un bloqueo, un hallazgo grave, un choque entre `CLAUDE.md` y el código), dilo y propón la alternativa.
3. **Contexto técnico.** Lee los documentos de `docs/modulos/` que toque la tarea (índice en `docs/README.md`) y, solo si hace falta, el código o las migraciones vigentes. Busca:
   - qué existe ya y se puede reutilizar;
   - trampas: reglas copiadas en varias funciones, comportamientos que hoy contradicen la tarea, textos visibles que dejarán de ser ciertos;
   - qué afecta a producción (migraciones, datos existentes).
4. **Decisiones.** Separa lo que decide el usuario (diseño, UX, jugabilidad, economía, textos visibles, flujo de pantallas) de lo que decides tú (backend, infraestructura).
   - Lo del usuario: pregúntalo con `AskUserQuestion`, agrupado (hasta 4 preguntas por llamada), con opciones concretas y una recomendada. Usa `preview` para comparar disposiciones de pantalla.
   - No preguntes lo que ya esté decidido en `CLAUDE.md`.
   - Lo tuyo: decídelo y explícalo en el prompt, como propuesta que la otra sesión puede mejorar.
5. **Apuntar lo aprobado.** Añade las respuestas a `CLAUDE.md` > "Estado y pendientes" como un punto "… aprobado (AAAA-MM-DD)", con el mismo estilo que los demás. Enlázalo desde la tarea de la hoja de ruta. No hagas commit: dilo en el resumen.
6. **Prompt.** Escríbelo en un bloque de código, en español, para una sesión nueva sin este contexto:
   - Qué tarea es y dónde están las reglas aprobadas: remite a `CLAUDE.md` y no copies todas las reglas, salvo los datos que hagan falta para no equivocarse.
   - Qué documentos de `docs/modulos/` leer antes de empezar.
   - Subtareas en orden, un commit cada una. En cada subtarea, lo que encontraste en el paso 3 (archivos, funciones, trampas) y las decisiones de backend propuestas.
   - Tests esperados (Vitest en `game-core`, pgTAP en la BD) y documentos que actualizar.
   - Recordatorios: migraciones con la CLI y sin tocar datos sin confirmación; no hacer push sin avisar (el CI despliega a producción); al terminar, resumen y esperar confirmación.
   - Lo que quede por confirmar con el usuario, marcado como tal.
7. **Cierre.** Después del prompt, en 2 o 3 líneas: por qué es este el siguiente paso, qué has cambiado (`CLAUDE.md` sin commit) y qué no has comprobado.
