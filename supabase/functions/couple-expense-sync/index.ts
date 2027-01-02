import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

function reply(status: number, body: unknown) {
  return new Response(JSON.stringify(body), {
    status, headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

// Não usa a service role. Chama a RPC sync_couple_expense com a sessão de quem
// fez o pedido, e é a base de dados que valida sessão, pertença e casal ativo.
// force_resync e delete_only, enviados por versões antigas da app, são ignorados:
// a RPC decide pelo estado "liquidado" da despesa.
serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const authorization = req.headers.get("Authorization");
    const apikey = req.headers.get("apikey");
    if (!authorization || !apikey) return reply(401, { error: "Unauthorized" });

    const { couple_expense_id } = await req.json();
    if (!couple_expense_id) return reply(400, { error: "Missing couple_expense_id" });

    const supabase = createClient(SUPABASE_URL, apikey, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const { data: synced, error, status } = await supabase.rpc("sync_couple_expense", {
      p_couple_expense_id: couple_expense_id,
    });

    if (error) {
      // 42501: o papel anon não pode executar a RPC.
      if (status === 401 || error.code === "PT401" || error.code === "42501") {
        return reply(401, { error: "Unauthorized" });
      }
      if (error.code === "PT403") return reply(403, { error: "Couple not active" });
      if (error.code === "PT404") return reply(404, { error: "Expense not found" });
      console.error("Sync couple expense failed: code", error.code, "status", status);
      return reply(500, { error: "Internal error" });
    }

    return reply(200, { success: true, synced });
  } catch (err) {
    console.error("Function error:", err instanceof Error ? err.name : "unknown");
    return reply(500, { error: "Internal error" });
  }
});
