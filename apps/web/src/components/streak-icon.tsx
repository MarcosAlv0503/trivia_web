import type { StreakStage } from "@trivia/game-core";

// Icono de la racha: evoluciona con su fase (game-core > streakStage). A color con los tokens de globals.css y borde
// de pegatina, como los iconos de modo y de título. Apagado (hoy aún no cuenta): el mismo dibujo en gris.

const BORDER = "var(--color-sticker)";
const DROP = "var(--color-streak-drop)";
const ORANGE = "var(--color-streak-orange)";
const VIOLET = "var(--color-streak-violet)";
const ELECTRIC = "var(--color-streak-electric)";
const YELLOW = "var(--color-play)";
const RED = "var(--color-ko)";
const PINK = "var(--color-accent)";

/** Forma rellena; con `outline`, con el borde de pegatina. */
function Shape({ d, fill, outline = false }: { d: string; fill: string; outline?: boolean }) {
  return (
    <path
      d={d}
      fill={fill}
      stroke={outline ? BORDER : "none"}
      strokeWidth={1.5}
      strokeLinejoin="round"
    />
  );
}

/** Trazo de color con borde de pegatina (dos pasadas: borde ancho debajo). */
function Line({ d, color, width = 1.3 }: { d: string; color: string; width?: number }) {
  return (
    <>
      <path
        d={d}
        fill="none"
        stroke={BORDER}
        strokeWidth={width + 1.5}
        strokeLinecap="round"
        strokeLinejoin="round"
      />
      <path
        d={d}
        fill="none"
        stroke={color}
        strokeWidth={width}
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    </>
  );
}

const SHINE = (d: string) => (
  <path
    d={d}
    fill="none"
    stroke="#fff"
    strokeOpacity={0.7}
    strokeWidth={1.2}
    strokeLinecap="round"
  />
);

function Spark({
  x,
  y,
  r = 1.8,
  color = YELLOW,
}: {
  x: number;
  y: number;
  r?: number;
  color?: string;
}) {
  const k = r * 0.28;
  return (
    <path
      d={`M${x} ${y - r}C${x + k} ${y - k} ${x + k} ${y - k} ${x + r} ${y}C${x + k} ${y + k} ${x + k} ${y + k} ${x} ${y + r}C${x - k} ${y + k} ${x - k} ${y + k} ${x - r} ${y}C${x - k} ${y - k} ${x - k} ${y - k} ${x} ${y - r}z`}
      fill={color}
      stroke={BORDER}
      strokeWidth={0.6}
    />
  );
}

const DROP_PATH = "M12 2.6C12 2.6 5.2 10.3 5.2 14.9a6.8 6.8 0 0 0 13.6 0C18.8 10.3 12 2.6 12 2.6z";
// Llama de una lengua: exterior, media e interior.
const FLAME =
  "M12 2.4C13 6 17.6 8.4 17.6 14A5.6 5.6 0 0 1 6.4 14c0-2.5 1.3-4.2 2.5-5.2 0 1.7.6 2.8 1.6 3.3-.4-3.3.2-6.9 1.5-9.7z";
const FLAME_TALL =
  "M12 1.6c1.2 3.8 6.3 6.3 6.3 12.4a6.3 6.3 0 0 1-12.6 0c0-3 1.4-5 2.8-6.2-.1 2 .5 3.4 1.7 4-.4-3.6.3-7.4 1.8-10.2z";
const FLAME_MID =
  "M12 6.6c.9 2.7 4 4.5 4 8.4a4 4 0 0 1-8 0c0-1.7.8-3 1.8-3.7.1 1.1.5 1.8 1.2 2.2-.3-2.5.1-4.9 1-6.9z";
const FLAME_CORE =
  "M12 10.8c.6 2.1 2.6 3.1 2.6 5.5a2.6 2.6 0 0 1-5.2 0c0-1.2.6-2 1.2-2.5.1.8.4 1.3.9 1.5-.2-1.6 0-3.2.5-4.5z";
// Llamarada: tres lenguas y más ancha.
const BLAZE =
  "M12 1.4c1 3 3 4.6 3.8 6.2.6-1 .8-2.2.6-3.4 2.6 2.4 3.8 5.8 3.8 9.4a8.2 8.2 0 0 1-16.4 0c0-3 1.2-5.6 3.2-7.4 0 1.6.4 2.8 1.2 3.6.2-3.2 1.6-6.2 3.8-8.4z";
const BLAZE_MID =
  "M12 6c1 3 4.6 4.8 4.6 9.2a4.6 4.6 0 0 1-9.2 0c0-1.8.9-3.2 2-4 .1 1.2.6 2 1.4 2.4-.3-2.8.2-5.4 1.2-7.6z";
const FLICK = "M16.6 4.6c1.1 1.2 1.3 2.4.6 3.4-.3-1.1-.8-1.8-1.5-2.4.5-.2.8-.5.9-1z";

const STAGES: Record<Exclude<StreakStage, 0>, React.ReactNode> = {
  // Gota.
  1: (
    <>
      <Shape d={DROP_PATH} fill={DROP} outline />
      {SHINE("M8.7 13.8a3.6 3.6 0 0 0 1.5 3.6")}
    </>
  ),
  // Gota temblorosa: algo ladeada y con rayas de temblor a los lados.
  2: (
    <>
      <g transform="rotate(-8 12 14)">
        <Shape d={DROP_PATH} fill={DROP} outline />
        {SHINE("M8.7 13.8a3.6 3.6 0 0 0 1.5 3.6")}
      </g>
      <Line d="M3.4 10.6c-.8 1.2-.8 2.8 0 4" color={DROP} width={1.1} />
      <Line d="M20.6 11.6c.8 1.2.8 2.8 0 4" color={DROP} width={1.1} />
      <Line d="M1.4 12c-.3.6-.3 1.3 0 1.8" color={DROP} width={0.9} />
      <Line d="M22.6 13c.3.6.3 1.3 0 1.8" color={DROP} width={0.9} />
    </>
  ),
  // Llama simple naranja y amarilla.
  3: (
    <>
      <Shape d={FLAME} fill={ORANGE} outline />
      <Shape d={FLAME_CORE} fill={YELLOW} />
    </>
  ),
  // Llama rojiza, más alta y con una chispa suelta.
  4: (
    <>
      <Shape d={FLAME_TALL} fill={RED} outline />
      <Shape d={FLAME_MID} fill={ORANGE} />
      <Shape d={FLAME_CORE} fill={YELLOW} />
      <Shape d={FLICK} fill={ORANGE} outline />
    </>
  ),
  // Llamarada violenta: tres lenguas y chispas alrededor.
  5: (
    <>
      <Shape d={BLAZE} fill={RED} outline />
      <Shape d={BLAZE_MID} fill={ORANGE} />
      <Shape d={FLAME_CORE} fill={YELLOW} />
      <Spark x={3} y={4.6} r={1.5} color={ORANGE} />
      <Spark x={21.2} y={3.2} />
      <Spark x={21.6} y={19.4} r={1.3} color={ORANGE} />
    </>
  ),
  // Llama roja y morada.
  6: (
    <>
      <Shape d={BLAZE} fill={VIOLET} outline />
      <Shape d={BLAZE_MID} fill={RED} />
      <Shape d={FLAME_CORE} fill={PINK} />
      <Spark x={3} y={4.6} r={1.5} color={PINK} />
      <Spark x={21.2} y={3.2} color={RED} />
    </>
  ),
  // Llama morada eléctrica: núcleo casi blanco y rayos a los lados.
  7: (
    <>
      <Shape d="M3.4 1.6 1.2 7h2.4l-1.3 4.4L6.8 5.2H4.3l1.4-3.6z" fill={ELECTRIC} outline />
      <Shape d="M20.6 1.6 22.8 7h-2.4l1.3 4.4-4.5-6.2h2.5l-1.4-3.6z" fill={ELECTRIC} outline />
      <Shape d={BLAZE} fill={VIOLET} outline />
      <Shape d={BLAZE_MID} fill={ELECTRIC} />
      <Shape d={FLAME_CORE} fill="#fff" />
      <Spark x={21.6} y={19.2} r={1.4} color={ELECTRIC} />
      <Spark x={2.6} y={18.4} r={1.2} color={ELECTRIC} />
    </>
  ),
};

/** Icono de una fase de la racha (1 gota... 7 llama morada eléctrica). `off`: apagado, en gris. */
export function StreakIcon({
  stage,
  off = false,
  size = 24,
  className = "",
}: {
  stage: Exclude<StreakStage, 0>;
  off?: boolean;
  size?: number;
  className?: string;
}) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      aria-hidden="true"
      className={`shrink-0 ${off ? "opacity-70 grayscale" : ""} ${className}`}
    >
      {STAGES[stage]}
    </svg>
  );
}
