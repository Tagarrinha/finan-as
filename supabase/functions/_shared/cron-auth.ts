// Autorização das tarefas diárias. verify_jwt não chega: aceita também a chave
// pública da app e a sessão de qualquer utilizador. O pg_cron envia, além do
// Authorization, um segredo que só existe no Vault e nos segredos das funções.

export const CRON_HEADER = "x-cron-secret";
const MIN_LENGTH = 32;

const digest = async (text: string) =>
  new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text)));

// Devolve null se o pedido vier do pg_cron, ou a resposta a dar se não vier.
export async function rejectUnlessCron(req: Request): Promise<Response | null> {
  const expected = Deno.env.get("CRON_SECRET") ?? "";
  if (expected.length < MIN_LENGTH) {
    // Sem segredo configurado, ninguém entra.
    console.error("CRON_SECRET missing or too short");
    return new Response(JSON.stringify({ error: "Internal error" }), { status: 500 });
  }

  // Comparar resumos do mesmo tamanho, sem parar na primeira diferença, não
  // revela pelo tempo de resposta quantos caracteres estavam certos.
  const [a, b] = await Promise.all([digest(req.headers.get(CRON_HEADER) ?? ""), digest(expected)]);
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a[i] ^ b[i];
  if (diff === 0) return null;

  return new Response(JSON.stringify({ error: "Unauthorized" }), { status: 401 });
}
