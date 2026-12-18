import Link from "next/link";
import { useTranslations } from "next-intl";
import { STREAK, streakStage } from "@trivia/game-core";
import { buttonClassName } from "@/components/button";
import { DailyIcon } from "@/components/icons";
import { StreakIcon } from "@/components/streak-icon";
import { StreakCount } from "@/features/streak/streak-count";
import { startDaily, startRecovery } from "./actions";
import { DailySquares } from "./daily-squares";
import type { Daily } from "./types";

/**
 * Tarjeta del reto de hoy en la portada: tu racha, jugar o tus cuadritos si ya lo has terminado y, si hoy se puede,
 * salvar la racha con el reto de ayer. No hay "continuar": la portada cierra antes el reto y la recuperación empezados
 * (close_started_daily); sin terminar solo puede quedar uno sin ninguna pregunta vista.
 */
export function DailyCard({ daily }: { daily: Daily }) {
  const t = useTranslations("Daily");
  const tStreak = useTranslations("Streak");
  const { match, streak, recovery } = daily;
  return (
    <section className="flex w-full flex-col gap-3 rounded-card bg-surface p-5 sticker">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h2 className="flex items-center gap-2 text-2xl font-bold">
          <DailyIcon size={30} />
          {t("title", { number: daily.number })}
        </h2>
        <StreakCount days={streak.current} today={streak.today} className="text-lg" />
      </div>
      {recovery && !recovery.match?.finished && (
        <div className="flex flex-col gap-2 rounded-2xl bg-surface-2 p-4 sticker">
          <p className="flex items-center gap-2 font-display text-xl font-bold">
            <StreakIcon stage={Math.max(1, streakStage(recovery.days)) as 1} off size={32} />
            {tStreak("recoverTitle", { days: recovery.days })}
          </p>
          <p className="font-bold text-fg-muted">
            {tStreak("recoverBody", {
              number: recovery.number,
              min: STREAK.recoveryMinCorrect,
            })}
          </p>
          <form action={startRecovery} className="self-end">
            <button type="submit" className={buttonClassName("primary")}>
              {tStreak("recoverButton")}
            </button>
          </form>
        </div>
      )}
      {match?.finished ? (
        <>
          <DailySquares rounds={match.rounds} size={36} />
          <p className="font-bold text-fg-muted">
            {t("result", {
              correct: match.correct,
              total: match.rounds.length,
              points: match.score,
            })}
          </p>
          <Link href="/daily" className={buttonClassName("secondary", "self-end")}>
            {t("seeResult")}
          </Link>
        </>
      ) : (
        <>
          <p className="font-bold text-fg-muted">
            {t("summary")}
            <br />
            {t("tagline")}
          </p>
          <form action={startDaily} className="self-end">
            <button type="submit" className={buttonClassName("play")}>
              {t("play")}
            </button>
          </form>
        </>
      )}
    </section>
  );
}
