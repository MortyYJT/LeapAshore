// The login client (openspec/changes/archive/2026-10-30-account-login). The session lives in an httpOnly cookie the
// browser cannot read, so "who am I" is always a request to `/api/auth/me`.

export interface Account {
  id: string;
  hasPassword: boolean;
  profileVersion: number;
  displayName: string | null;
  avatar: string | null;
  email: string;
  createdAt: string | null;
}

export interface AuthState {
  authEnabled: boolean;
  authVersion?: number;
  account: Account | null;
}

export interface VerifyResult {
  account: Account;
  created: boolean;
}

/** A refusal from an auth route, with the fields the dialog shows. */
export class AuthApiError extends Error {
  readonly status: number;
  readonly code: string;
  readonly retryAfter: number | null;
  readonly remaining: number | null;

  constructor(status: number, code: string, message: string, retryAfter: number | null = null, remaining: number | null = null) {
    super(message);
    this.status = status;
    this.code = code;
    this.retryAfter = retryAfter;
    this.remaining = remaining;
  }
}

const EMAIL = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;

export function normalizeEmail(raw: string): string {
  return raw.trim().toLowerCase();
}

export function isPlausibleEmail(raw: string): boolean {
  const email = normalizeEmail(raw);
  return email.length <= 254 && EMAIL.test(email);
}

export function isSixDigits(code: string): boolean {
  return /^\d{6}$/.test(code);
}

const FALLBACK: Record<number, string> = {
  401: "需要登录。",
  404: "登录未开启。",
  429: "操作太频繁，请稍后再试。",
  502: "验证码邮件发送失败，请稍后再试。",
};

/** The error a refused response stands for. The server's `detail` object wins when it has one. */
export function authErrorFrom(status: number, body: unknown): AuthApiError {
  const detail = (body as { detail?: unknown } | null)?.detail;
  if (detail && typeof detail === "object" && !Array.isArray(detail) && typeof (detail as { code?: unknown }).code === "string") {
    const d = detail as { code: string; message?: string; retryAfter?: number; remaining?: number };
    return new AuthApiError(status, d.code, d.message || FALLBACK[status] || "出错了，请稍后再试。", d.retryAfter ?? null, d.remaining ?? null);
  }
  const text = typeof detail === "string" ? detail : FALLBACK[status] ?? `请求失败（HTTP ${status}）。`;
  return new AuthApiError(status, `http_${status}`, text);
}

async function call<T>(path: string, init: RequestInit = {}): Promise<T> {
  const response = await fetch(path, {
    credentials: "same-origin",
    cache: "no-store",
    headers: init.body ? { "Content-Type": "application/json" } : undefined,
    ...init,
  });
  const body = await response.json().catch(() => null);
  if (!response.ok) throw authErrorFrom(response.status, body);
  return body as T;
}

export function fetchAuthState(): Promise<AuthState> {
  return call<AuthState>("/api/auth/me", { cache: "no-store" });
}

export type CodePurpose = "login" | "register" | "reset";

export function requestLoginCode(email: string, purpose: CodePurpose): Promise<{ sent: boolean; resendAfter: number }> {
  return call("/api/auth/code", { method: "POST", body: JSON.stringify({ email: normalizeEmail(email), purpose }) });
}

export function verifyLoginCode(email: string, code: string): Promise<VerifyResult> {
  return call("/api/auth/verify", { method: "POST", body: JSON.stringify({ email: normalizeEmail(email), code, purpose: "login" }) });
}

export function signInWithPassword(email: string, password: string): Promise<VerifyResult> {
  return call("/api/auth/login", { method: "POST", body: JSON.stringify({ email: normalizeEmail(email), password }) });
}

export function register(email: string, code: string, password: string): Promise<VerifyResult> {
  return call("/api/auth/register", { method: "POST", body: JSON.stringify({ email: normalizeEmail(email), code, password }) });
}

export function resetPassword(email: string, code: string, password: string): Promise<{ changed: boolean }> {
  return call("/api/auth/reset-password", { method: "POST", body: JSON.stringify({ email: normalizeEmail(email), code, password }) });
}

/** Clearing a value sends null. Syncing a local preview intentionally sends both fields. */
export function identityChanges(account: Pick<Account, "displayName" | "avatar">, name: string, avatar: string, localOnly: boolean) {
  const displayName = name.trim();
  return {
    ...(localOnly || displayName !== (account.displayName ?? "") ? { displayName: displayName || null } : {}),
    ...(localOnly || avatar !== (account.avatar ?? "") ? { avatar: avatar || null } : {}),
  };
}

export function updateIdentity(account: Pick<Account, "id" | "profileVersion">, changes: Partial<Pick<Account, "displayName" | "avatar">>): Promise<{account: Account}> {
  return call("/api/auth/identity", {
    method: "PUT", body: JSON.stringify({ accountId: account.id, version: account.profileVersion, ...changes }),
  });
}

export function passwordError(password: string, confirm: string) {
  const length = Array.from(password.normalize("NFC")).length;
  if (length < 15 || length > 128) return "密码需为 15–128 个字符。";
  if (password !== confirm) return "两次密码不一致。";
  return null;
}

export function logout(): Promise<{ ok: boolean }> {
  return call("/api/auth/logout", { method: "POST" });
}

export function deleteAccount(email: string): Promise<{ deleted: boolean }> {
  return call("/api/auth/account", { method: "DELETE", body: JSON.stringify({ email: normalizeEmail(email) }) });
}

/** Fired on `window` after login, logout or deletion, so every server read on screen reloads. */
export const AUTH_CHANGED = "leapashore:auth-changed";

/** Revision zero is untouched. A deliberately cleared cloud profile must stay clear. */
export function displayIdentity(account: Account | null, local: {name: string; avatar: string}) {
  if (!account) return {name: "", avatar: "", localOnly: false};
  if (account.profileVersion === 0 && (local.name || local.avatar)) {
    return {name: local.name, avatar: local.avatar, localOnly: true};
  }
  return {name: account.displayName ?? "", avatar: account.avatar ?? "", localOnly: false};
}
