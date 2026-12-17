import { useTranslations } from "next-intl";
import { CheckIcon, CloseIcon } from "./icons";

/** Resultado de una pregunta: acierto, fallo, sin responder (tiempo agotado o cerrada) o pendiente (`null`). */
export type AnswerMark = "hit" | "miss" | "none" | null;

/** La caja de una respuesta recién dada: sin elegir nada cuenta como sin responder (igual que `answer_mark` en SQL). */
export function markOf(isCorrect: boolean, chose: boolean): AnswerMark {
  return isCorrect ? "hit" : chose ? "miss" : "none";
}

/** Rellena con pendientes hasta `length` (p. ej. la ronda que el rival aún no ha jugado). */
export function padMarks(marks: AnswerMark[] | null | undefined, length: number): AnswerMark[] {
  return Array.from({ length }, (_, i) => marks?.[i] ?? null);
}

const STYLE = {
  hit: "border-sticker bg-ok text-ink",
  miss: "border-sticker bg-ko text-ink",
  none: "border-sticker bg-fg-muted text-ink",
  pending: "border-fg-muted/50",
};

/** Cajas con el resultado de una serie de preguntas, en orden. */
export function ResultBoxes({ marks, size = 20 }: { marks: AnswerMark[]; size?: number }) {
  const t = useTranslations("Results");
  const icon = Math.round(size * 0.7);
  return (
    <ol className="flex shrink-0 gap-1">
      {marks.map((mark, i) => (
        <li
          key={i}
          className={`grid place-items-center rounded-md border-2 ${STYLE[mark ?? "pending"]}`}
          style={{ width: size, height: size }}
        >
          {mark === "hit" && <CheckIcon size={icon} />}
          {mark === "miss" && <CloseIcon size={icon} />}
          {mark === "none" && (
            <span className="h-[3px] rounded-full bg-current" style={{ width: icon * 0.7 }} />
          )}
          <span className="sr-only">{t(mark ?? "pending")}</span>
        </li>
      ))}
    </ol>
  );
}
