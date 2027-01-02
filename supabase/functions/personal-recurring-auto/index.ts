// ============================================================
// supabase/functions/personal-recurring-auto/index.ts
// Cron job: todos os dias às 8h15 (15 min depois do casal)
// ============================================================

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { rejectUnlessCron } from "../_shared/cron-auth.ts";

const supabase = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!
);

function nextDate(freq: string, from: string, diasCustom: number | null): string {
  const d = new Date(from + "T12:00:00");
  if (freq === "mensal")  d.setMonth(d.getMonth() + 1);
  if (freq === "semanal") d.setDate(d.getDate() + 7);
  if (freq === "anual")   d.setFullYear(d.getFullYear() + 1);
  if (freq === "custom" && diasCustom) d.setDate(d.getDate() + diasCustom);
  return d.toISOString().slice(0, 10);
}

serve(async (req) => {
  try {
    const rejected = await rejectUnlessCron(req);
    if (rejected) return rejected;

    const today = new Date().toISOString().slice(0, 10);

    // Busca todas as recorrentes pessoais vencidas e ativas
    const { data: dueItems, error, status } = await supabase
      .from("recurring_expenses")
      .select("*")
      .eq("ativa", true)
      .lte("proxima_data", today);

    if (error) {
      console.error("Error fetching due items: code", error.code, "status", status);
      return new Response(JSON.stringify({ error: "Internal error" }), { status: 500 });
    }

    if (!dueItems?.length) {
      return new Response(JSON.stringify({ message: "No due items", processed: 0 }), { status: 200 });
    }

    let processed = 0;
    let errors = 0;

    for (const r of dueItems) {
      try {
        // Cria a despesa e avança a data numa só transação. A função SQL tranca a
        // recorrente, por isso chamadas repetidas ou simultâneas não duplicam.
        const { data: result, error: runError, status: runStatus } = await supabase
          .rpc("process_recurring_expense", {
            p_id: r.id,
            p_due: r.proxima_data,
            p_today: today,
            p_next: nextDate(r.frequencia, r.proxima_data, r.dias_custom),
          });

        if (runError) {
          console.error(`Error processing recurring ${r.id}: code`, runError.code, "status", runStatus);
          errors++;
          continue;
        }

        if (result !== "created") continue;

        processed++;
        console.log(`Processed personal recurring ${r.id}`);

      } catch (itemErr) {
        console.error(`Error processing item ${r.id}:`, itemErr instanceof Error ? itemErr.name : "unknown");
        errors++;
      }
    }

    return new Response(
      JSON.stringify({ success: true, processed, errors }),
      { status: 200, headers: { "Content-Type": "application/json" } }
    );

  } catch (err) {
    console.error("Function error:", err instanceof Error ? err.name : "unknown");
    return new Response(JSON.stringify({ error: "Internal error" }), { status: 500 });
  }
});
