import { useState, CSSProperties, FormEvent, ReactNode } from "react";
import { supabase } from "./supabase";
import { setRecovering } from "./passwordRecovery";

const MIN_LENGTH = 8;

const font = "'Sora',sans-serif";
const inp: CSSProperties = { width: "100%", background: "rgba(255,255,255,0.06)", border: "1px solid rgba(255,255,255,0.1)", borderRadius: 10, padding: "13px 14px", color: "#e2e8f0", fontSize: 14, boxSizing: "border-box", outline: "none", fontFamily: font };
const lbl: CSSProperties = { fontSize: 11, fontWeight: 700, color: "#64748b", textTransform: "uppercase", letterSpacing: "0.08em", display: "block", marginBottom: 6 };
const text: CSSProperties = { fontSize: 13, lineHeight: 1.6, color: "#94a3b8", margin: "0 0 18px" };
const primary = (busy: boolean): CSSProperties => ({ width: "100%", padding: "14px 0", background: "linear-gradient(135deg,#5DA9FF,#8B6DFF)", border: "none", borderRadius: 12, color: "#fff", fontWeight: 800, fontSize: 15, cursor: busy ? "not-allowed" : "pointer", fontFamily: font, opacity: busy ? 0.7 : 1 });
const secondary: CSSProperties = { width: "100%", marginTop: 12, padding: "8px 0", background: "none", border: "none", color: "#94a3b8", fontSize: 13, cursor: "pointer", fontFamily: font };

function errorMessage(error: { code?: string; status?: number; name?: string }) {
  if (error.code === "same_password") return "A password nova tem de ser diferente da atual.";
  if (error.code === "weak_password") return "Esta password é demasiado fraca. Escolhe uma mais longa.";
  if (error.status === 429) return "Fizeste demasiados pedidos. Espera uns minutos e tenta outra vez.";
  if (error.name === "AuthSessionMissingError" || error.status === 401 || error.status === 403) return "Este link já não é válido. Pede um novo.";
  return "Não foi possível concluir. Verifica a ligação e tenta outra vez.";
}

function ErrorBox({ children }: { children: ReactNode }) {
  return <div role="alert" style={{ background: "#450a0a", border: "1px solid rgba(239,68,68,0.3)", borderRadius: 9, padding: "10px 13px", marginBottom: 16, fontSize: 12, color: "#f87171" }}>⚠️ {children}</div>;
}

function Screen({ title, children }: { title: string; children: ReactNode }) {
  return (
    <div style={{ minHeight: "100vh", background: "#0A0D14", display: "flex", alignItems: "center", justifyContent: "center", padding: "24px 20px", boxSizing: "border-box", fontFamily: font }}>
      <link href="https://fonts.googleapis.com/css2?family=Sora:wght@400;600;700;800&display=swap" rel="stylesheet" />
      <div style={{ width: "100%", maxWidth: 380 }}>
        <div style={{ textAlign: "center", marginBottom: 24 }}>
          <img src="/favicon.svg" alt="" width="40" height="40" style={{ borderRadius: 9, marginBottom: 12 }} />
          <h1 style={{ fontSize: 24, fontWeight: 800, color: "#f1f5f9", letterSpacing: "-0.5px", lineHeight: 1.25, margin: 0 }}>{title}</h1>
        </div>
        <div style={{ background: "rgba(21,27,45,0.8)", border: "1px solid rgba(255,255,255,0.08)", borderRadius: 20, padding: "26px 22px" }}>{children}</div>
      </div>
    </div>
  );
}

/** Pede o email com o link de recuperação. */
export function ForgotPassword({ initialEmail, onBack }: { initialEmail: string; onBack: () => void }) {
  const [email, setEmail] = useState(initialEmail);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [sent, setSent] = useState(false);

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!email.trim()) { setError("Preenche o email."); return; }
    setError(""); setBusy(true);
    const { error } = await supabase.auth.resetPasswordForEmail(email.trim(), { redirectTo: window.location.origin + "/" });
    setBusy(false);
    if (error) setError(errorMessage(error)); else setSent(true);
  }

  if (sent) return (
    <Screen title="Vê o teu email">
      {/* Não diz se a conta existe. */}
      <p style={text}>Se houver uma conta com o email <strong style={{ color: "#e2e8f0", overflowWrap: "anywhere" }}>{email.trim()}</strong>, vais receber um link para definir uma password nova. Vê também a pasta de spam.</p>
      <button type="button" onClick={onBack} style={primary(false)}>Voltar ao login</button>
    </Screen>
  );

  return (
    <Screen title="Recuperar a password">
      <form onSubmit={submit}>
        <p style={text}>Escreve o email da tua conta. Enviamos um link para definires uma password nova.</p>
        <div style={{ marginBottom: 18 }}>
          <label htmlFor="reset-email" style={lbl}>Email</label>
          <input id="reset-email" style={inp} type="email" autoComplete="email" placeholder="email@exemplo.com" value={email} onChange={e => setEmail(e.target.value)} />
        </div>
        {error && <ErrorBox>{error}</ErrorBox>}
        <button type="submit" disabled={busy} style={primary(busy)}>{busy ? "A enviar..." : "Enviar link"}</button>
        <button type="button" onClick={onBack} style={secondary}>Voltar ao login</button>
      </form>
    </Screen>
  );
}

/** Define a password nova, depois de abrir o link do email. */
export function NewPassword({ email, onDone }: { email: string; onDone: () => void }) {
  const [password, setPassword] = useState("");
  const [repeat, setRepeat] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [saved, setSaved] = useState(false);

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (password.length < MIN_LENGTH) { setError(`A password precisa de pelo menos ${MIN_LENGTH} caracteres.`); return; }
    if (password !== repeat) { setError("As duas passwords não são iguais."); return; }
    setError(""); setBusy(true);
    const { error } = await supabase.auth.updateUser({ password });
    setBusy(false);
    if (error) { setError(errorMessage(error)); return; }
    setRecovering(false);
    setSaved(true);
  }

  async function cancel() {
    setRecovering(false);
    await supabase.auth.signOut({ scope: "local" });
    onDone();
  }

  if (saved) return (
    <Screen title="Password alterada">
      <p style={text}>A partir de agora, entra com a password nova.</p>
      <button type="button" onClick={onDone} style={primary(false)}>Continuar para a app</button>
    </Screen>
  );

  return (
    <Screen title="Define uma password nova">
      <form onSubmit={submit}>
        <p style={text}>Conta: <strong style={{ color: "#e2e8f0", overflowWrap: "anywhere" }}>{email}</strong></p>
        <input type="email" autoComplete="username" value={email} readOnly hidden />
        <div style={{ marginBottom: 12 }}>
          <label htmlFor="new-password" style={lbl}>Password nova</label>
          <input id="new-password" style={inp} type="password" autoComplete="new-password" placeholder={`Mínimo ${MIN_LENGTH} caracteres`} value={password} onChange={e => setPassword(e.target.value)} />
        </div>
        <div style={{ marginBottom: 18 }}>
          <label htmlFor="repeat-password" style={lbl}>Repete a password</label>
          <input id="repeat-password" style={inp} type="password" autoComplete="new-password" value={repeat} onChange={e => setRepeat(e.target.value)} />
        </div>
        {error && <ErrorBox>{error}</ErrorBox>}
        <button type="submit" disabled={busy} style={primary(busy)}>{busy ? "A guardar..." : "Guardar password"}</button>
        <button type="button" onClick={cancel} style={secondary}>Sair sem alterar</button>
      </form>
    </Screen>
  );
}
