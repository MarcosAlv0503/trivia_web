// Preferencias de este dispositivo (no de la cuenta): tamaño de texto, sonido, vibración y tiempo ampliado.

export const TEXT_SIZES = ["normal", "large", "xlarge"] as const;
export type TextSize = (typeof TEXT_SIZES)[number];
// En cookie para que el servidor pinte ya el tamaño elegido (sin parpadeo); el CSS está en globals.css.
export const TEXT_SIZE_COOKIE = "TEXT_SIZE";

export function isTextSize(value: string | undefined): value is TextSize {
  return TEXT_SIZES.includes(value as TextSize);
}

export function setTextSize(size: TextSize) {
  document.cookie = `${TEXT_SIZE_COOKIE}=${size}; path=/; max-age=${60 * 60 * 24 * 365}; samesite=lax`;
  document.documentElement.dataset.textSize = size;
}

// Sonido y vibración: activados salvo que se apaguen. Tiempo ampliado (30 s en la rápida): apagado salvo que se
// active. localStorage puede fallar (modo privado): se usa el valor por defecto.
const DEFAULTS = { sound: true, vibration: true, extendedTime: false };
type Toggle = keyof typeof DEFAULTS;

export function isEnabled(toggle: Toggle) {
  try {
    const value = localStorage.getItem(`pref:${toggle}`);
    return value === null ? DEFAULTS[toggle] : value === "on";
  } catch {
    return DEFAULTS[toggle];
  }
}

export function setEnabled(toggle: Toggle, enabled: boolean) {
  try {
    localStorage.setItem(`pref:${toggle}`, enabled ? "on" : "off");
  } catch {}
}
