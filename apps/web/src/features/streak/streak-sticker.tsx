"use client";

import { useEffect, useState } from "react";
import { AnimatePresence, motion, useReducedMotion } from "motion/react";
import { streakStage, streakStageUp } from "@trivia/game-core";
import { StreakIcon } from "@/components/streak-icon";
import { playSound } from "@/features/game/sfx";

// Momentos de la transformación (s, desde que cae la pegatina): el icono viejo tiembla y se carga, y a los
// MORPH_AT estalla en el nuevo (el sonido streakUp dura lo mismo hasta su acorde).
const CHARGE_AT = 0.5;
const MORPH_AT = CHARGE_AT + 0.6;

/**
 * Pegatina "¡Racha de N días!" (`label`, ya traducido) que cae como las de acierto y nivel, con su icono. Si al pasar
 * de `from` a `days` sube de fase, el icono de la fase anterior se transforma en el nuevo. Suena al aparecer.
 */
export function StreakSticker({
  days,
  from,
  label,
  delay = 0,
}: {
  days: number;
  from: number;
  label: string;
  delay?: number;
}) {
  const reduceMotion = useReducedMotion();
  const stageUp = streakStageUp(from, days);
  const before = Math.max(1, streakStage(from)) as Parameters<typeof StreakIcon>[0]["stage"];
  const after = Math.max(1, streakStage(days)) as typeof before;
  const [stage, setStage] = useState(stageUp && !reduceMotion ? before : after);

  useEffect(() => {
    const timers = [
      setTimeout(
        () => playSound(stageUp ? "streakUp" : "streak"),
        (delay + (stageUp ? CHARGE_AT : 0)) * 1000,
      ),
    ];
    if (stageUp && !reduceMotion)
      timers.push(setTimeout(() => setStage(after), (delay + MORPH_AT) * 1000));
    return () => timers.forEach(clearTimeout);
  }, [stageUp, reduceMotion, delay, after]);

  const morphing = stageUp && !reduceMotion;
  return (
    <motion.p
      aria-live="polite"
      className="flex items-center gap-2 rounded-full bg-play py-1 pr-5 pl-2 font-display text-2xl font-bold text-ink sticker"
      initial={{ opacity: 0, y: reduceMotion ? 0 : -28, scale: reduceMotion ? 1 : 0.7 }}
      animate={
        reduceMotion
          ? { opacity: 1 }
          : {
              opacity: [0, 1, 1, 1],
              y: [-28, 4, 0, 0],
              scale: [0.7, 1.08, 0.95, 1],
              rotate: [0, -3, 2, 0],
            }
      }
      transition={{ delay, duration: 0.45, times: [0, 0.35, 0.65, 1] }}
    >
      <span className="relative grid size-11 place-items-center">
        {/* Destello al cambiar de fase. */}
        {morphing && (
          <motion.span
            className="absolute inset-0 rounded-full bg-white"
            initial={{ opacity: 0, scale: 0.2 }}
            animate={{ opacity: [0, 0.9, 0], scale: [0.2, 1.8, 2.2] }}
            transition={{ delay: delay + MORPH_AT - 0.05, duration: 0.45 }}
          />
        )}
        <AnimatePresence mode="popLayout" initial={false}>
          <motion.span
            key={stage}
            className="relative"
            initial={{ scale: 0, rotate: -30 }}
            animate={
              morphing && stage === before
                ? {
                    scale: [1, 1, 1.15, 1.3],
                    rotate: [0, -8, 8, -10, 10, 0],
                    transition: { delay: delay + CHARGE_AT, duration: MORPH_AT - CHARGE_AT },
                  }
                : { scale: [0, 1.35, 1], rotate: 0, transition: { duration: 0.4 } }
            }
            exit={{ scale: 0, opacity: 0, transition: { duration: 0.1 } }}
          >
            <StreakIcon stage={stage} size={44} />
          </motion.span>
        </AnimatePresence>
      </span>
      {label}
    </motion.p>
  );
}
