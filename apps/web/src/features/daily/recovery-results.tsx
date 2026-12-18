"use client";

import Link from "next/link";
import { motion } from "motion/react";
import { useTranslations } from "next-intl";
import { STREAK } from "@trivia/game-core";
import { BackLink } from "@/components/back-link";
import { buttonClassName } from "@/components/button";
import { Mascot } from "@/components/mascot";
import { useOutcomeOnce } from "@/features/game/match-outcome";
import { XpGain } from "@/features/progress/xp-gain";
import { StreakSticker } from "@/features/streak/streak-sticker";
import { DailySquares } from "./daily-squares";
import type { Daily, DailyMatch } from "./types";

// La pegatina de la racha, después de la XP (que anima hasta 1,3 s si se sube de nivel).
const STICKER_AT = 1.8;

/** Resultado de la recuperación de la racha: salvada (con la pegatina de la racha) o rota. */
export function RecoveryResults({
  daily,
  recovery,
  match,
}: {
  daily: Daily;
  recovery: NonNullable<Daily["recovery"]>;
  match: DailyMatch;
}) {
  const t = useTranslations("Daily");
  const tStreak = useTranslations("Streak");
  const saved = recovery.saved === true;
  // La pegatina solo sale la primera vez que se ve en este dispositivo (al terminar).
  const { showing } = useOutcomeOnce(`recovery:${match.id}`);

  return (
    <main className="mx-auto flex min-h-dvh w-full max-w-md flex-col gap-6 p-4 sm:p-6">
      <div className="flex items-center gap-3">
        <BackLink href="/" label={t("back")} />
        <h1 className="text-3xl font-bold">{t("title", { number: recovery.number })}</h1>
      </div>

      <div className="flex flex-col items-center gap-4">
        <motion.div
          initial={{ scale: 0.5, rotate: -10, opacity: 0 }}
          animate={{ scale: 1, rotate: 0, opacity: 1 }}
          transition={{ type: "spring", bounce: 0.5 }}
          className="drop-shadow-[0_6px_0_var(--color-sticker)]"
        >
          <Mascot size={110} variant={saved ? "party" : "tired"} />
        </motion.div>
        <p className="font-display text-3xl font-bold">
          {saved ? tStreak("saved") : tStreak("broken")}
        </p>
        <DailySquares rounds={match.rounds} size={42} />
        <p className="font-display text-2xl font-bold">
          {t("result", {
            correct: match.correct,
            total: match.rounds.length,
            points: match.score,
          })}
        </p>
        {!saved && (
          <p className="text-center font-bold text-fg-muted">
            {tStreak("brokenSub", { min: STREAK.recoveryMinCorrect })}
          </p>
        )}
        {match.xp && <XpGain {...match.xp} />}
        {saved && showing && (
          <StreakSticker
            days={daily.streak.current}
            from={recovery.days}
            label={tStreak("sticker", { days: daily.streak.current })}
            delay={STICKER_AT}
          />
        )}
      </div>

      <Link href="/" className={buttonClassName("play", "mt-auto w-full text-center")}>
        {tStreak("home")}
      </Link>
    </main>
  );
}
