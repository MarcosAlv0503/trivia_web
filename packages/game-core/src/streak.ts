/**
 * Racha diaria (las reglas viven en SQL: migraciones streak_days, streak_recovery y shared_streak).
 * - `stages`: días con los que empieza cada fase del icono (gota, gota temblorosa, llama... llama morada).
 * - `sharedMinDays`: la racha compartida con un amigo se enseña a partir de estos días.
 * - `recoveryMinCorrect`: aciertos para salvar la racha con el reto de ayer. Espejo del trigger daily_streak_day.
 */
export const STREAK = {
  stages: [1, 3, 7, 14, 30, 60, 100],
  sharedMinDays: 2,
  recoveryMinCorrect: 4,
} as const;

/** 0 = sin racha; de 1 (gota) a 7 (llama morada eléctrica). */
export type StreakStage = 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7;

/** Fase del icono de una racha de `days` días. */
export function streakStage(days: number): StreakStage {
  return STREAK.stages.filter((min) => days >= min).length as StreakStage;
}

/**
 * Si al pasar de `from` a `to` días el icono sube de fase (y hay una fase anterior de la que transformarse: empezar
 * una racha no cuenta). Normalmente `from = to - 1`; al recuperar la racha puede saltar varias fases.
 */
export function streakStageUp(from: number, to: number): boolean {
  const before = streakStage(from);
  return before > 0 && streakStage(to) > before;
}
