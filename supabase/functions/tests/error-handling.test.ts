// Testes do tratamento de erros de couple-expense-sync. As tarefas diárias estão em
// recurring-auto.test.ts. A base de dados é simulada: nada sai para a rede.
//
// npx deno@2 test --no-lock --node-modules-dir=none --allow-env \
//   --import-map=supabase/functions/tests/import_map.json supabase/functions/tests/
import { takeHandler } from "./serve_stub.ts";

const BASE = "http://supabase.test";
const KEY = "SENTINEL_SERVICE_KEY";
Deno.env.set("SUPABASE_URL", BASE);
Deno.env.set("SERVICE_ROLE_KEY", KEY);
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", KEY);

// Valores que nunca podem aparecer em logs, nem em respostas de erro.
const SECRETS = [
  "SENTINEL_DESC", "SENTINEL_USER_1", "SENTINEL_USER_2", "SENTINEL_DB_MESSAGE",
  "SENTINEL_DB_DETAILS", "SENTINEL_DB_HINT", "SENTINEL_EXCEPTION", KEY,
];

const DB_ERROR = {
  code: "23514",
  message: "SENTINEL_DB_MESSAGE SENTINEL_DESC",
  details: "Failing row contains (SENTINEL_DB_DETAILS, SENTINEL_USER_1, SENTINEL_DESC)",
  hint: "SENTINEL_DB_HINT",
};

const COUPLE = { id: "c1", user1_id: "SENTINEL_USER_1", user2_id: "SENTINEL_USER_2" };
const EXPENSE = {
  id: "e1", couple_id: "c1", descricao: "SENTINEL_DESC", valor: 10,
  split_user1: 5, split_user2: 5, cat: "casa", data: "2026-01-01", tipo: "necessidade",
};

type Reply = unknown | (() => never);
// Chave: "MÉTODO tabela" (ou "POST rpc/nome").
type Routes = Record<string, Reply>;

const dbError = () => new Response(JSON.stringify(DB_ERROR), { status: 400 });
const networkError = () => {
  throw new TypeError(`SENTINEL_EXCEPTION error sending request for url (${BASE}/?descricao=eq.SENTINEL_DESC)`);
};

// Cada import regista o serve() da função, que o stub guarda.
await import("../couple-expense-sync/index.ts");
const sync = takeHandler();
const handlers = { sync };

async function run(handler: keyof typeof handlers, routes: Routes, body = "{}") {
  const logs: string[] = [];
  const calls: string[] = [];
  const original = { fetch: globalThis.fetch, log: console.log, error: console.error, warn: console.warn };
  const capture = (...args: unknown[]) => {
    logs.push(args.map((a) => typeof a === "string" ? a : Deno.inspect(a, { depth: 10 })).join(" "));
  };
  console.log = console.error = console.warn = capture;
  globalThis.fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = new URL(input instanceof Request ? input.url : String(input));
    const key = `${init?.method ?? "GET"} ${url.pathname.replace("/rest/v1/", "")}`;
    calls.push(key);
    return Promise.resolve().then(() => {
      const reply = key in routes ? routes[key] : [];
      const value = typeof reply === "function" ? reply() : reply;
      return value instanceof Response ? value : new Response(JSON.stringify(value), { status: 200 });
    });
  };
  try {
    const res = await handlers[handler](new Request("http://fn.test", { method: "POST", body }));
    return { status: res.status, body: await res.text(), headers: res.headers, logs: logs.join("\n"), calls };
  } finally {
    globalThis.fetch = original.fetch;
    console.log = original.log;
    console.error = original.error;
    console.warn = original.warn;
  }
}

type Result = Awaited<ReturnType<typeof run>>;

function equal(actual: unknown, expected: unknown, what: string) {
  const [a, e] = [JSON.stringify(actual), JSON.stringify(expected)];
  if (a !== e) throw new Error(`${what}: esperado ${e}, obtido ${a}`);
}
function includes(text: string, part: string) {
  if (!text.includes(part)) throw new Error(`Falta "${part}" em: ${text}`);
}
function noLeak(r: Result) {
  for (const s of SECRETS) {
    if (r.logs.includes(s)) throw new Error(`${s} apareceu nos logs: ${r.logs}`);
    if (r.body.includes(s)) throw new Error(`${s} apareceu na resposta: ${r.body}`);
  }
}
function internalError(r: Result, log: string) {
  equal(r.status, 500, "status");
  equal(JSON.parse(r.body), { error: "Internal error" }, "resposta");
  includes(r.logs, log);
  noLeak(r);
}

const id = { couple_expense_id: "e1" };
const syncOk: Routes = { "GET couple_expenses": EXPENSE, "GET couples": COUPLE };

// ---------- couple-expense-sync ----------
const syncErrors: [string, Routes, string, string][] = [
  ["erro da base de dados ao inserir", { ...syncOk, "POST expenses": dbError }, JSON.stringify(id), "Insert synced expenses failed: code 23514 status 400"],
  ["falha de rede ao inserir", { ...syncOk, "POST expenses": networkError }, JSON.stringify(id), "Insert synced expenses failed"],
  ["JSON inválido", {}, "SENTINEL_EXCEPTION", "Function error: SyntaxError"],
  ["delete_only com erro da base de dados", { "DELETE expenses": dbError }, JSON.stringify({ ...id, delete_only: true }), "Delete synced expenses failed: code 23514 status 400"],
  ["delete_only com falha de rede", { "DELETE expenses": networkError }, JSON.stringify({ ...id, delete_only: true }), "Delete synced expenses failed"],
  ["force_resync com erro ao apagar", { ...syncOk, "DELETE expenses": dbError }, JSON.stringify({ ...id, force_resync: true }), "Delete before resync failed: code 23514 status 400"],
];
for (const [name, routes, body, log] of syncErrors) {
  Deno.test(`couple-expense-sync: ${name}`, async () => {
    const r = await run("sync", routes, body);
    internalError(r, log);
    equal(r.headers.get("Access-Control-Allow-Origin"), "*", "CORS");
    if (name.startsWith("force_resync")) equal(r.calls, ["DELETE expenses"], "não insere depois de falhar");
  });
}

const syncUnchanged: [string, Routes, unknown, number, unknown][] = [
  ["sincroniza", syncOk, id, 200, { success: true }],
  ["force_resync", syncOk, { ...id, force_resync: true }, 200, { success: true }],
  ["delete_only", {}, { ...id, delete_only: true }, 200, { success: true, deleted: true }],
  ["já sincronizada", { ...syncOk, "GET expenses": [{ id: "x" }] }, id, 200, { success: true, skipped: true }],
  ["sem ID", {}, {}, 400, { error: "Missing couple_expense_id" }],
  ["despesa inexistente", { "GET couple_expenses": dbError }, id, 404, { error: "Expense not found" }],
];
for (const [name, routes, body, status, expected] of syncUnchanged) {
  Deno.test(`couple-expense-sync mantém: ${name}`, async () => {
    const r = await run("sync", routes, JSON.stringify(body));
    equal(r.status, status, "status");
    equal(JSON.parse(r.body), expected, "resposta");
    noLeak(r);
  });
}
