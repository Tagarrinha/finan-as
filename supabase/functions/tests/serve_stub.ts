// Substitui o serve() nos testes: guarda o handler em vez de abrir uma porta.
type Handler = (req: Request) => Response | Promise<Response>;

let current: Handler | undefined;

export function serve(handler: Handler) {
  current = handler;
}

export function takeHandler(): Handler {
  if (!current) throw new Error("No handler registered");
  const handler = current;
  current = undefined;
  return handler;
}
