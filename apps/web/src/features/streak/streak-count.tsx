import { useTranslations } from "next-intl";
import { streakStage } from "@trivia/game-core";
import { StreakIcon } from "@/components/streak-icon";

/** Icono de la racha y "N días". Apagado (gris) si hoy aún no cuenta o no hay racha. */
export function StreakCount({
  days,
  today,
  size = 28,
  className = "",
}: {
  days: number;
  today: boolean;
  size?: number;
  className?: string;
}) {
  const t = useTranslations("Streak");
  return (
    <span className={`flex items-center gap-1 font-display font-bold ${className}`}>
      <StreakIcon
        stage={Math.max(1, streakStage(days)) as 1}
        off={!today || days === 0}
        size={size}
      />
      <span>
        <span className="sr-only">{t("label")}: </span>
        {t("days", { days })}
      </span>
    </span>
  );
}
