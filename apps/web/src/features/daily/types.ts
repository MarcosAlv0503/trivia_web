import type { XpGained } from "@/features/progress/xp-gain";

// Forma de lo que devuelve get_daily (los tipos generados solo dicen `Json`).

/** Una pregunta del reto como cuadrito: su categoría y si se acertó (null = aún sin responder). */
export type DailyRound = {
  categoryId: string;
  name: string;
  color: string;
  correct: boolean | null;
};

export type DailyResult = { score: number; correct: number; rounds: DailyRound[] };

/** Partida del reto del jugador (la de hoy, o la recuperación del reto de ayer). */
export type DailyMatch = DailyResult & { id: string; finished: boolean; xp: XpGained | null };

export type Daily = {
  number: number;
  /** Partida del jugador hoy; `null` si aún no ha empezado. */
  match:
    | (DailyMatch & {
        /** "Mejor que el X % de hoy" (solo terminado); null con menos de 10 que lo hayan terminado o X < 1. */
        betterThan?: number | null;
      })
    | null;
  /** Amigos que ya lo han terminado, por puntos (vacío hasta que el jugador lo termina). */
  friends: (DailyResult & { id: string; username: string; avatarId: string; xp: number })[];
  /** Racha actual (hasta hoy o ayer), la mejor y si hoy ya cuenta. */
  streak: { current: number; best: number; today: boolean };
  /** Recuperar la racha con el reto de ayer: se ofrece hoy, o ya se ha intentado hoy; si no, null. */
  recovery: {
    /** Número del reto de ayer. */
    number: number;
    /** La racha que se salva (la que acaba anteayer). */
    days: number;
    match: DailyMatch | null;
    /** null hasta terminarla; después, si ayer cuenta. */
    saved: boolean | null;
  } | null;
};
