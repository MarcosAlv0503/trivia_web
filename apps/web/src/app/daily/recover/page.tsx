import { redirect } from "next/navigation";
import { RecoveryResults } from "@/features/daily/recovery-results";
import type { Daily } from "@/features/daily/types";
import { QuickGame } from "@/features/game/quick/quick-game";
import { getAuthContext, requireProfile } from "@/features/profile/queries";

/** Recuperar la racha: el reto de ayer se juega aquí, como el reto, y aquí se ve si se ha salvado. */
export default async function RecoverPage() {
  await requireProfile();
  const { supabase } = await getAuthContext();
  const { data } = await supabase.rpc("get_daily");
  const daily = data as unknown as Daily | null;
  const recovery = daily?.recovery;
  if (!daily || !recovery?.match) redirect("/");
  if (!recovery.match.finished)
    return <QuickGame key={recovery.match.id} matchId={recovery.match.id} daily />;
  return <RecoveryResults daily={daily} recovery={recovery} match={recovery.match} />;
}
