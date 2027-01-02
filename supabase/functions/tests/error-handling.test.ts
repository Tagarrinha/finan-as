// Testes do tratamento de erros de couple-expense-sync, couple-recurring-auto
// e personal-recurring-auto. A base de dados é simulada: nada sai para a rede.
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
  "SENTINEL_USER_TOKEN",
];

const DB_ERROR = {
  code: "23514",
  message: "SENTINEL_DB_MESSAGE SENTINEL_DESC",
  details: "Failing row contains (SENTINEL_DB_DETAILS, SENTINEL_USER_1, SENTINEL_DESC)",
  hint: "SENTINEL_DB_HINT",
};

const COUPLE = { id: "c1", status: "active", user1_id: "SENTINEL_USER_1", user2_id: "SENTINEL_USER_2" };
const EXPENSE = {
  id: "e1", couple_id: "c1", descricao: "SENTINEL_DESC", valor: 10,
  split_user1: 5, split_user2: 5, cat: "casa", data: "2026-01-01", tipo: "necessidade",
};
const RECURRING = {
  ...EXPENSE, id: "r1", user_id: "SENTINEL_USER_1", frequencia: "mensal",
  proxima_data: "2026-01-01", liquidado_auto: true, world: "pessoal", couples: COUPLE,
};

type Reply = unknown | (() => never);
// Chave: "MÉTODO tabela" (ou "POST rpc/nome").
type Routes = Record<string, Reply>;

const dbError = () => new Response(JSON.stringify(DB_ERROR), { status: 400 });
const networkError = () => {
  throw new TypeError(`SENTINEL_EXCEPTION error sending request for url (${BASE}/?descricao=eq.SENTINEL_DESC)`);
};

const SESSION = { Authorization: "Bearer SENTINEL_USER_TOKEN", apikey: "SENTINEL_PUBLIC_KEY" };

// Cada import regista o serve() da função, que o stub guarda.
await import("../couple-expense-sync/index.ts");
const sync = takeHandler();
await import("../couple-recurring-auto/index.ts");
const couple = takeHandler();
await import("../personal-recurring-auto/index.ts");
const personal = takeHandler();
const handlers = { sync, couple, personal };

async function run(handler: keyof typeof handlers, routes: Routes, body = "{}", headers: Record<string, string> = SESSION) {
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
    const res = await handlers[handler](new Request("http://fn.test", { method: "POST", body, headers }));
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
const RPC = "POST rpc/sync_couple_expense";
const rpcError = (code: string, status: number) => () =>
  new Response(JSON.stringify({ ...DB_ERROR, code }), { status });

// ---------- couple-expense-sync ----------
const syncErrors: [string, Routes, string, string][] = [
  ["erro da base de dados", { [RPC]: dbError }, JSON.stringify(id), "Sync couple expense failed: code 23514 status 400"],
  ["falha de rede", { [RPC]: networkError }, JSON.stringify(id), "Sync couple expense failed"],
  ["JSON inválido", {}, "SENTINEL_EXCEPTION", "Function error: SyntaxError"],
];
for (const [name, routes, body, log] of syncErrors) {
  Deno.test(`couple-expense-sync: ${name}`, async () => {
    const r = await run("sync", routes, body);
    internalError(r, log);
    equal(r.headers.get("Access-Control-Allow-Origin"), "*", "CORS");
  });
}

const syncReplies: [string, Routes, unknown, Record<string, string>, number, unknown, string[]][] = [
  ["sincroniza", { [RPC]: true }, id, SESSION, 200, { success: true, synced: true }, [RPC]],
  ["ignora delete_only", { [RPC]: true }, { ...id, delete_only: true }, SESSION, 200, { success: true, synced: true }, [RPC]],
  ["ignora force_resync", { [RPC]: false }, { ...id, force_resync: true }, SESSION, 200, { success: true, synced: false }, [RPC]],
  ["sem ID", {}, {}, SESSION, 400, { error: "Missing couple_expense_id" }, []],
  ["sem Authorization", {}, { ...id, delete_only: true }, { apikey: "x" }, 401, { error: "Unauthorized" }, []],
  ["sem apikey", {}, id, { Authorization: "x" }, 401, { error: "Unauthorized" }, []],
  ["sessão expirada", { [RPC]: rpcError("PGRST303", 401) }, id, SESSION, 401, { error: "Unauthorized" }, [RPC]],
  ["só chave pública", { [RPC]: rpcError("42501", 401) }, id, SESSION, 401, { error: "Unauthorized" }, [RPC]],
  ["casal inativo", { [RPC]: rpcError("PT403", 403) }, id, SESSION, 403, { error: "Couple not active" }, [RPC]],
  ["não é membro ou não existe", { [RPC]: rpcError("PT404", 404) }, id, SESSION, 404, { error: "Expense not found" }, [RPC]],
];
for (const [name, routes, body, headers, status, expected, calls] of syncReplies) {
  Deno.test(`couple-expense-sync: ${name}`, async () => {
    const r = await run("sync", routes, JSON.stringify(body), headers);
    equal(r.status, status, "status");
    equal(JSON.parse(r.body), expected, "resposta");
    equal(r.calls, calls, "chamadas à base de dados");
    noLeak(r);
  });
}

Deno.test("couple-expense-sync: usa a sessão de quem chama, nunca a service role", async () => {
  const original = globalThis.fetch;
  let sent = new Headers();
  globalThis.fetch = (_input, init) => {
    sent = new Headers(init?.headers);
    return Promise.resolve(new Response("true"));
  };
  try {
    await handlers.sync(new Request("http://fn.test", { method: "POST", body: JSON.stringify(id), headers: SESSION }));
  } finally {
    globalThis.fetch = original;
  }
  equal([sent.get("Authorization"), sent.get("apikey")], [SESSION.Authorization, SESSION.apikey], "cabeçalhos");
});

// ---------- funções recorrentes ----------
const recurring = [
  { fn: "couple", name: "couple-recurring-auto", due: "GET couple_recurring_expenses", insert: "POST couple_expenses", inserted: { id: "e1" }, done: "Processed recurring r1" },
  { fn: "personal", name: "personal-recurring-auto", due: "GET recurring_expenses", insert: "POST expenses", inserted: [], done: "Processed personal recurring r1" },
] as const;

for (const f of recurring) {
  const ok: Routes = { [f.due]: [RECURRING], [f.insert]: f.inserted };

  Deno.test(`${f.name}: erro da base de dados ao ler`, async () => {
    internalError(await run(f.fn, { [f.due]: dbError }), "Error fetching due items: code 23514 status 400");
  });
  Deno.test(`${f.name}: falha de rede ao ler`, async () => {
    internalError(await run(f.fn, { [f.due]: networkError }), "Error fetching due items");
  });
  Deno.test(`${f.name}: exceção inesperada`, async () => {
    // Um objeto em vez de uma lista faz falhar o ciclo, fora do try de cada item.
    internalError(await run(f.fn, { [f.due]: { length: 1, x: "SENTINEL_DESC" } }), "Function error: TypeError");
  });
  Deno.test(`${f.name}: erro ao criar uma despesa`, async () => {
    const r = await run(f.fn, { ...ok, [f.insert]: dbError });
    equal(r.status, 200, "status");
    equal(JSON.parse(r.body), { success: true, processed: 0, errors: 1 }, "resposta");
    includes(r.logs, "Error creating expense for recurring r1: code 23514 status 400");
    noLeak(r);
  });
  Deno.test(`${f.name}: exceção num item`, async () => {
    const r = await run(f.fn, { ...ok, [f.due]: [{ ...RECURRING, proxima_data: "SENTINEL_DESC" }] });
    equal(r.status, 200, "status");
    equal(JSON.parse(r.body), { success: true, processed: 0, errors: 1 }, "resposta");
    includes(r.logs, "Error processing item r1: RangeError");
    noLeak(r);
  });
  Deno.test(`${f.name} mantém: processa sem dados pessoais nos logs`, async () => {
    const r = await run(f.fn, ok);
    equal(r.status, 200, "status");
    equal(JSON.parse(r.body), { success: true, processed: 1, errors: 0 }, "resposta");
    equal(r.logs, f.done, "logs");
  });
}

Deno.test("couple-recurring-auto: erro ao sincronizar", async () => {
  const r = await run("couple", {
    "GET couple_recurring_expenses": [RECURRING],
    "POST couple_expenses": { id: "e1" },
    "POST rpc/insert_couple_expense": dbError,
  });
  equal(JSON.parse(r.body), { success: true, processed: 1, errors: 0 }, "resposta");
  includes(r.logs, "Error syncing expense for recurring r1: code 23514 status 400");
  noLeak(r);
});

Deno.test("couple-recurring-auto: ignora casais que não estão ativos", async () => {
  for (const status of ["pending", "rejected"]) {
    const r = await run("couple", {
      "GET couple_recurring_expenses": [{ ...RECURRING, couples: { ...COUPLE, status } }],
    });
    equal(r.calls, ["GET couple_recurring_expenses"], "chamadas");
  }
});
