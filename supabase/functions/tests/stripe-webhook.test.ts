// Testes da stripe-webhook com a biblioteca real do Stripe e avisos assinados
// com um segredo inventado. A rede é simulada: nada sai para o Stripe nem para
// o Supabase. Comando em error-handling.test.ts.
import { takeHandler } from "./serve_stub.ts";

const BASE = "http://supabase.test";
const SECRET = "whsec_teste";
Deno.env.set("SUPABASE_URL", BASE);
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "chave-de-teste");
Deno.env.set("SUPABASE_ANON_KEY", "chave-anon-de-teste");
Deno.env.set("STRIPE_SECRET_KEY", "sk_test_inventada");

await import("../stripe-webhook/index.ts");
const handler = takeHandler();

const PREMIUM = "price_1TYVLwDTJaEAWlCFMU8ZNasn";

async function sign(payload: string, secret = SECRET, t = Math.floor(Date.now() / 1000)) {
  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey("raw", enc.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const mac = new Uint8Array(await crypto.subtle.sign("HMAC", key, enc.encode(`${t}.${payload}`)));
  return `t=${t},v1=${[...mac].map((b) => b.toString(16).padStart(2, "0")).join("")}`;
}

const subscription = (type: string, status = "active") =>
  JSON.stringify({
    id: "evt_1", object: "event", type,
    data: { object: { id: "sub_1", object: "subscription", customer: "cus_1", status, items: { data: [{ price: { id: PREMIUM } }] } } },
  });

type Call = { key: string; body: Record<string, unknown> | null };

async function run(body: string, signature: string | null, opts: { known?: boolean; secret?: string | null } = {}) {
  const secret = opts.secret === undefined ? SECRET : opts.secret;
  if (secret === null) Deno.env.delete("STRIPE_WEBHOOK_SECRET");
  else Deno.env.set("STRIPE_WEBHOOK_SECRET", secret);
  const calls: Call[] = [];
  const logs: string[] = [];
  const original = { fetch: globalThis.fetch, log: console.log, error: console.error };
  console.log = console.error = (...a: unknown[]) => {
    logs.push(a.map((x) => typeof x === "string" ? x : Deno.inspect(x, { depth: 10 })).join(" "));
  };
  globalThis.fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = new URL(input instanceof Request ? input.url : String(input));
    const method = init?.method ?? "GET";
    let sent = null;
    try { sent = JSON.parse(String(init?.body)); } catch { /* sem corpo JSON */ }
    calls.push({ key: `${method} ${url.pathname}`, body: sent });
    const json = (v: unknown, status = 200) =>
      Promise.resolve(new Response(JSON.stringify(v), { status, headers: { "Content-Type": "application/json" } }));
    if (url.host === "api.stripe.com") return json({ object: "list", data: [{ id: "cs_1", client_reference_id: "user_novo" }] });
    if (method === "GET") return opts.known ? json({ user_id: "user_1" }) : json({ code: "PGRST116" }, 406);
    return json([]);
  };
  try {
    const headers: Record<string, string> = signature === null ? {} : { "stripe-signature": signature };
    const res = await handler(new Request("http://fn.test", { method: "POST", body, headers }));
    return { status: res.status, body: await res.text(), calls, logs: logs.join("\n") };
  } finally {
    globalThis.fetch = original.fetch;
    console.log = original.log;
    console.error = original.error;
  }
}

function equal(actual: unknown, expected: unknown, what: string) {
  const [a, e] = [JSON.stringify(actual), JSON.stringify(expected)];
  if (a !== e) throw new Error(`${what}: esperado ${e}, obtido ${a}`);
}
const write = (calls: Call[], method: string) => calls.find((c) => c.key === `${method} /rest/v1/subscriptions`)?.body;
const emails = (calls: Call[]) => calls.filter((c) => c.key.endsWith("/subscription-email")).length;

const created = subscription("customer.subscription.created");

Deno.test("stripe-webhook: cliente novo fica Premium e recebe o email", async () => {
  const r = await run(created, await sign(created));
  equal(r.status, 200, "status");
  const row = write(r.calls, "POST");
  equal([row?.user_id, row?.plan, row?.status], ["user_novo", "premium", "active"], "subscrição");
  equal(emails(r.calls), 1, "emails");
});

Deno.test("stripe-webhook: cliente conhecido é atualizado sem novo email", async () => {
  const body = subscription("customer.subscription.updated", "past_due");
  const r = await run(body, await sign(body), { known: true });
  equal(r.status, 200, "status");
  const row = write(r.calls, "POST");
  equal([row?.user_id, row?.plan, row?.status], ["user_1", "free", "inactive"], "subscrição");
  equal(emails(r.calls), 0, "emails");
});

Deno.test("stripe-webhook: cancelamento volta ao plano grátis", async () => {
  const body = subscription("customer.subscription.deleted", "canceled");
  const r = await run(body, await sign(body));
  equal(r.status, 200, "status");
  const row = write(r.calls, "PATCH");
  equal([row?.plan, row?.status], ["free", "inactive"], "subscrição");
});

const old = Math.floor(Date.now() / 1000) - 3600;
const refused: [string, string, string | null, string | null, number][] = [
  ["sem assinatura", created, null, SECRET, 400],
  ["assinatura de outro segredo", created, await sign(created, "whsec_outro"), SECRET, 400],
  ["corpo alterado depois de assinado", created.replace("cus_1", "cus_2"), await sign(created), SECRET, 400],
  ["assinatura antiga repetida", created, await sign(created, SECRET, old), SECRET, 400],
  ["assinatura mal formada", created, "lixo", SECRET, 400],
  ["segredo por configurar", created, await sign(created), null, 500],
  ["segredo vazio", created, await sign(created), "", 500],
];
for (const [name, body, signature, secret, status] of refused) {
  Deno.test(`stripe-webhook recusa: ${name}`, async () => {
    const r = await run(body, signature, { secret });
    equal(r.status, status, "status");
    equal(r.calls, [], "não contacta nada");
    if (/cus_|whsec_/.test(r.logs + r.body)) throw new Error(`Dados do pedido expostos: ${r.logs} ${r.body}`);
  });
}
