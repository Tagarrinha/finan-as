// Testes de couple-recurring-auto e personal-recurring-auto: quem pode chamar, o que
// pedem à base de dados e o que mostram. A base de dados é simulada: nada sai para a
// rede. As garantias contra duplicados estão em supabase/tests/recurring/.
//
// npx deno@2 test --parallel --no-lock --node-modules-dir=none --allow-env \
//   --import-map=supabase/functions/tests/import_map.json supabase/functions/tests/
import { takeHandler } from "./serve_stub.ts";

const KEY = "SENTINEL_SERVICE_KEY";
const CRON = "SENTINEL_CRON_SECRET_0123456789abcdef";
Deno.env.set("SUPABASE_URL", "http://supabase.test");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", KEY);

// Valores que nunca podem aparecer em logs nem em respostas.
const SECRETS = ["SENTINEL_DESC", "SENTINEL_USER", "SENTINEL_DB", "SENTINEL_EXCEPTION", KEY, CRON];

await import("../couple-recurring-auto/index.ts");
const couple = takeHandler();
await import("../personal-recurring-auto/index.ts");
const personal = takeHandler();

type Routes = Record<string, unknown>;
const dbError = () => new Response(JSON.stringify({
  code: "23514", message: "SENTINEL_DB SENTINEL_DESC", details: "SENTINEL_DB SENTINEL_USER", hint: "SENTINEL_DB",
}), { status: 400 });
const networkError = () => {
  throw new TypeError("SENTINEL_EXCEPTION error sending request (?descricao=eq.SENTINEL_DESC)");
};

const FNS = [
  { name: "couple-recurring-auto", handler: couple, due: "GET couple_recurring_expenses", rpc: "POST rpc/process_couple_recurring_expense", done: "Processed recurring r1" },
  { name: "personal-recurring-auto", handler: personal, due: "GET recurring_expenses", rpc: "POST rpc/process_recurring_expense", done: "Processed personal recurring r1" },
];
type Fn = typeof FNS[number];

const ITEM = {
  id: "r1", couple_id: "c1", user_id: "SENTINEL_USER", descricao: "SENTINEL_DESC", valor: 10,
  frequencia: "mensal", dias_custom: null, proxima_data: "2026-01-01", liquidado_auto: true,
};

async function run(f: Fn, routes: Routes, headers: Record<string, string> = { "x-cron-secret": CRON }, secret: string | null = CRON) {
  if (secret === null) Deno.env.delete("CRON_SECRET");
  else Deno.env.set("CRON_SECRET", secret);
  const logs: string[] = [];
  const calls: string[] = [];
  const bodies: Record<string, unknown>[] = [];
  const original = { fetch: globalThis.fetch, log: console.log, error: console.error, warn: console.warn };
  console.log = console.error = console.warn = (...args: unknown[]) => {
    logs.push(args.map((a) => typeof a === "string" ? a : Deno.inspect(a, { depth: 10 })).join(" "));
  };
  globalThis.fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = new URL(input instanceof Request ? input.url : String(input));
    const key = `${init?.method ?? "GET"} ${url.pathname.replace("/rest/v1/", "")}`;
    calls.push(key);
    if (init?.body) bodies.push(JSON.parse(String(init.body)));
    return Promise.resolve().then(() => {
      const reply = key in routes ? routes[key] : [];
      const value = typeof reply === "function" ? reply() : reply;
      return value instanceof Response ? value : new Response(JSON.stringify(value), { status: 200 });
    });
  };
  try {
    const res = await f.handler(new Request("http://fn.test", { method: "POST", body: "{}", headers }));
    const r = { status: res.status, body: await res.text(), logs: logs.join("\n"), calls, bodies };
    for (const s of SECRETS) {
      if (r.logs.includes(s)) throw new Error(`${s} apareceu nos logs: ${r.logs}`);
      if (r.body.includes(s)) throw new Error(`${s} apareceu na resposta: ${r.body}`);
    }
    return r;
  } finally {
    globalThis.fetch = original.fetch;
    console.log = original.log;
    console.error = original.error;
    console.warn = original.warn;
  }
}

function equal(actual: unknown, expected: unknown, what: string) {
  const [a, e] = [JSON.stringify(actual), JSON.stringify(expected)];
  if (a !== e) throw new Error(`${what}: esperado ${e}, obtido ${a}`);
}
function includes(text: string, part: string) {
  if (!text.includes(part)) throw new Error(`Falta "${part}" em: ${text}`);
}

for (const f of FNS) {
  const ok: Routes = { [f.due]: [ITEM], [f.rpc]: "created" };

  // ---------- quem pode chamar ----------
  const denied: [string, Record<string, string>][] = [
    ["sem cabeçalhos", {}],
    ["só com Authorization, como o pg_cron hoje", { Authorization: "Bearer jwt" }],
    ["chave pública em apikey", { apikey: "sb_publishable_x", Authorization: "Bearer jwt" }],
    ["service role sem o segredo", { Authorization: `Bearer ${KEY}` }],
    ["segredo errado", { "x-cron-secret": CRON.replace("f", "0") }],
    ["segredo incompleto", { "x-cron-secret": CRON.slice(0, -1) }],
    ["segredo vazio", { "x-cron-secret": "" }],
    ["segredo no cabeçalho errado", { Authorization: `Bearer ${CRON}` }],
  ];
  for (const [name, headers] of denied) {
    Deno.test(`${f.name} recusa: ${name}`, async () => {
      const r = await run(f, ok, headers);
      equal([r.status, r.body], [401, '{"error":"Unauthorized"}'], "resposta");
      equal(r.calls, [], "não toca na base de dados");
      equal(r.logs, "Unauthorized call", "logs");
    });
  }
  Deno.test(`${f.name} aceita CRON_SECRET colado com mudança de linha`, async () => {
    const r = await run(f, { [f.due]: [] }, { "x-cron-secret": CRON }, `${CRON}\n`);
    equal(r.status, 200, "status");
  });
  for (const [name, secret, sent] of [["ausente", null, ""], ["vazio", "", ""], ["curto", "abc", "abc"]] as const) {
    Deno.test(`${f.name} recusa todos se CRON_SECRET estiver ${name}`, async () => {
      const r = await run(f, ok, { "x-cron-secret": sent }, secret);
      equal([r.status, r.body], [500, '{"error":"Internal error"}'], "resposta");
      equal(r.logs, "CRON_SECRET missing or too short", "logs");
      equal(r.calls, [], "não toca na base de dados");
    });
  }

  // ---------- processamento ----------
  Deno.test(`${f.name}: processa numa só chamada à base de dados`, async () => {
    const r = await run(f, ok);
    equal([r.status, JSON.parse(r.body)], [200, { success: true, processed: 1, errors: 0 }], "resposta");
    equal(r.calls, [f.due, f.rpc], "chamadas");
    equal(r.logs, f.done, "logs");
    const today = new Date().toISOString().slice(0, 10);
    const { p_mensagem, ...params } = r.bodies[0];
    equal(params, { p_id: "r1", p_due: "2026-01-01", p_today: today, p_next: "2026-02-01" }, "parâmetros");
    if (f.handler === couple) includes(String(p_mensagem).replace(/\s/g, " "), "🔄 SENTINEL_DESC (liquidado automaticamente) — 10,00 €");
  });
  for (const result of ["skipped", "already_registered"]) {
    Deno.test(`${f.name}: ${result} não conta como processada`, async () => {
      const r = await run(f, { ...ok, [f.rpc]: result });
      equal(JSON.parse(r.body), { success: true, processed: 0, errors: 0 }, "resposta");
    });
  }
  Deno.test(`${f.name}: sem recorrentes vencidas`, async () => {
    const r = await run(f, { [f.due]: [] });
    equal([r.status, JSON.parse(r.body)], [200, { message: "No due items", processed: 0 }], "resposta");
  });
  Deno.test(`${f.name}: uma falha não impede as outras`, async () => {
    let n = 0;
    const r = await run(f, { [f.due]: [ITEM, ITEM], [f.rpc]: () => n++ ? "created" : dbError() });
    equal(JSON.parse(r.body), { success: true, processed: 1, errors: 1 }, "resposta");
    includes(r.logs, "Error processing recurring r1: code 23514 status 400");
  });

  // ---------- frequências ----------
  const frequencies: [string, number | null, string][] = [["semanal", null, "2026-01-08"], ["mensal", null, "2026-02-01"], ["anual", null, "2027-01-01"]];
  if (f.handler === personal) frequencies.push(["custom", 10, "2026-01-11"]);
  for (const [frequencia, dias_custom, next] of frequencies) {
    Deno.test(`${f.name}: ${frequencia} avança a data`, async () => {
      const r = await run(f, { ...ok, [f.due]: [{ ...ITEM, frequencia, dias_custom }] });
      equal(r.bodies[0].p_next, next, "p_next");
    });
  }

  // ---------- erros ----------
  Deno.test(`${f.name}: erro da base de dados ao ler`, async () => {
    const r = await run(f, { [f.due]: dbError });
    equal([r.status, r.body], [500, '{"error":"Internal error"}'], "resposta");
    includes(r.logs, "Error fetching due items: code 23514 status 400");
  });
  Deno.test(`${f.name}: falha de rede ao ler`, async () => {
    const r = await run(f, { [f.due]: networkError });
    equal([r.status, r.body], [500, '{"error":"Internal error"}'], "resposta");
    includes(r.logs, "Error fetching due items");
  });
  Deno.test(`${f.name}: falha de rede ao processar`, async () => {
    const r = await run(f, { ...ok, [f.rpc]: networkError });
    equal(JSON.parse(r.body), { success: true, processed: 0, errors: 1 }, "resposta");
  });
  Deno.test(`${f.name}: exceção inesperada`, async () => {
    // Um objeto em vez de uma lista faz falhar o ciclo, fora do try de cada item.
    const r = await run(f, { [f.due]: { length: 1, x: "SENTINEL_DESC" } });
    equal([r.status, r.body], [500, '{"error":"Internal error"}'], "resposta");
    includes(r.logs, "Function error: TypeError");
  });
  Deno.test(`${f.name}: data inválida num item`, async () => {
    const r = await run(f, { ...ok, [f.due]: [{ ...ITEM, proxima_data: "SENTINEL_DESC" }] });
    equal(JSON.parse(r.body), { success: true, processed: 0, errors: 1 }, "resposta");
    includes(r.logs, "Error processing item r1: RangeError");
  });
}

Deno.test("couple-recurring-auto: aviso falhado fica registado e a despesa conta", async () => {
  const r = await run(FNS[0], { [FNS[0].due]: [ITEM], [FNS[0].rpc]: "created_without_notification" });
  equal(JSON.parse(r.body), { success: true, processed: 1, errors: 0 }, "resposta");
  includes(r.logs, "Error notifying recurring r1");
});

Deno.test("couple-recurring-auto: por liquidar, o aviso diz que aguarda liquidação", async () => {
  const f = FNS[0];
  for (const liquidado_auto of [false, null]) {
    const r = await run(f, { [f.due]: [{ ...ITEM, liquidado_auto }], [f.rpc]: "created" });
    equal(r.calls, [f.due, f.rpc], "chamadas");
    equal(String(r.bodies[0].p_mensagem).replace(/\s/g, " "), "🔄 SENTINEL_DESC (aguarda liquidação) — 10,00 €", "aviso");
  }
});
