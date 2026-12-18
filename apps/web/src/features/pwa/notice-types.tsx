"use client";

import { useState } from "react";
import { useTranslations } from "next-intl";
import { createClient } from "@/lib/supabase/client";

/** Los tipos de `profiles.muted_notices`, en el orden del perfil. */
const TYPES = ["duels", "nudges", "daily", "streak", "friends"] as const;

/** Un interruptor por tipo de aviso; se guardan en la cuenta (valen en todos los dispositivos). */
export function NoticeTypes({ userId, initial }: { userId: string; initial: string[] }) {
  const t = useTranslations("Push");
  const [supabase] = useState(createClient);
  const [muted, setMuted] = useState(initial);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(false);

  async function toggle(type: string, on: boolean) {
    const next = on ? muted.filter((m) => m !== type) : [...muted, type];
    setBusy(true);
    setError(false);
    const { error } = await supabase
      .from("profiles")
      .update({ muted_notices: next })
      .eq("id", userId);
    if (error) setError(true);
    else setMuted(next);
    setBusy(false);
  }

  return (
    <div className="flex flex-col gap-2">
      {TYPES.map((type) => (
        <label key={type} className="flex items-center gap-3 font-bold">
          <input
            type="checkbox"
            className="size-5 accent-accent"
            checked={!muted.includes(type)}
            disabled={busy}
            onChange={(e) => void toggle(type, e.target.checked)}
          />
          {t(`types.${type}`)}
        </label>
      ))}
      {error && (
        <p role="alert" className="font-bold text-ko">
          {t("typesError")}
        </p>
      )}
    </div>
  );
}
