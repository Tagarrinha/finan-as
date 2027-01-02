// Lê o link de recuperação de password que o Supabase envia por email.
// Tem de ser importado antes de ./supabase: o cliente apaga o endereço assim que o lê.

const KEY = "mof-password-recovery";

const params = new URLSearchParams(window.location.hash.slice(1));

/** O link do email foi recusado (expirou ou já tinha sido usado). */
export const linkExpired = params.has("error_code") || params.has("error_description");

if (linkExpired) {
  window.history.replaceState(null, "", window.location.pathname + window.location.search);
} else if (params.get("type") === "recovery") {
  setRecovering(true);
}

/** Guardado na aba, para que recarregar a página não deixe entrar sem definir a password nova. */
export function setRecovering(on: boolean) {
  try {
    if (on) sessionStorage.setItem(KEY, "1");
    else sessionStorage.removeItem(KEY);
  } catch { /* armazenamento bloqueado: fica só em memória, no estado da app */ }
}

export function isRecovering() {
  try { return sessionStorage.getItem(KEY) === "1"; } catch { return params.get("type") === "recovery"; }
}
