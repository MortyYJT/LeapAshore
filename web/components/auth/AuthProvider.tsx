"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { createContext, Fragment, useCallback, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from "react";

import { LoadingPanel } from "@/components/ui";
import { AUTH_CHANGED, fetchAuthState, logout, type Account, type AuthState } from "@/lib/auth";
import { forgetModelKey } from "@/lib/model-key";
import { clearDraft, discardForeignDraft, draftOwner } from "@/lib/portfolio-draft";
import { SESSION_ENDED } from "@/lib/hooks/resource";
import { clearResourceCache } from "@/lib/resource-cache";

import { LoginDialog } from "./LoginDialog";
import { useNavigation } from "@/components/shell/Navigation";

interface AuthContext {
  /** Null until `/api/auth/me` has answered (or when it could not be read). */
  state: AuthState | null;
  ready: boolean;
  /** Login mode is on and nobody is logged in: private data and writes are behind the dialog. */
  gated: boolean;
  /**
   * Resolve true once the caller may act: at once with login mode off or a session present, otherwise after
   * the dialog has logged in (and, on a first registration, the info step has been saved or skipped). False
   * when the visitor closes the dialog. The caller then finishes what it was doing with the values it holds,
   * which is how an advisor message typed before logging in is still sent afterwards.
   */
  requireLogin: () => Promise<boolean>;
  /** The header's 登录: after the dialog the visitor lands on `landing`. */
  openLogin: (landing?: string) => void;
  openPasswordSettings: () => void;
  applyIdentity: (account: Account) => void;
  /** A conflict reload needs a fresh answer. Ordinary reads may reuse the last good identity. */
  refresh: (options?: { requireFresh?: boolean }) => Promise<AuthState | null>;
  signOut: () => Promise<void>;
}

const Ctx = createContext<AuthContext | null>(null);

export function useAuth(): AuthContext {
  const value = useContext(Ctx);
  if (!value) throw new Error("useAuth outside AuthProvider");
  return value;
}

function announce() {
  // What was read for whoever was here before is dropped before anything reads for the new session.
  clearResourceCache();
  window.dispatchEvent(new Event(AUTH_CHANGED));
}

function accountOf(state: AuthState | null) {
  return state?.account ? (state.account.id ?? state.account.email) : null;
}

export function AuthProvider({ children }: { children: ReactNode }) {
  const { push } = useNavigation();
  const router = useRouter();
  const [state, setState] = useState<AuthState | null>(null);
  const [ready, setReady] = useState(false);
  const [dialog, setDialog] = useState<{ landing: string | null; passwordOwner?: Account } | null>(null);
  const stateRef = useRef<AuthState | null>(null);
  const waiting = useRef<((ok: boolean) => void) | null>(null);

  // A change of signed-in owner must drop page state too, including the shared application rail.
  // Keep the anonymous page mounted through login so pending advisor messages can continue.
  const [visit, setVisit] = useState(0);
  const setSession = useCallback((next: AuthState) => {
    const previous = accountOf(stateRef.current);
    if (previous && previous !== accountOf(next)) setVisit(n => n + 1);
    stateRef.current = next;
    setState(next);
  }, []);

  const readId = useRef(0);
  const lastAccount = useRef<string | null | undefined>(undefined);
  const refresh = useCallback<AuthContext["refresh"]>(async ({ requireFresh } = {}) => {
    const id = ++readId.current;
    try {
      const next = await fetchAuthState();
      if (id !== readId.current) return requireFresh ? null : stateRef.current;
      // A newly keyed portfolio mounts with the next account. Drop the old cached rows before
      // that first render, even when the switch happened in a different tab.
      if (lastAccount.current !== undefined && lastAccount.current !== accountOf(next)) clearResourceCache();
      setSession(next);
      return next;
    } catch {
      return requireFresh ? null : stateRef.current;
    } finally {
      setReady(true);
    }
  }, [setSession]);

  useEffect(() => {
    void refresh();
  }, [refresh]);

  // A read of the account's data was refused as signed out (lib/hooks/useResource.ts): read the
  // session again. A change of account also drops the previous account's cached data.
  useEffect(() => {
    const ended = () => void refresh();
    const active = () => {
      // This tab may have seen the logout before another tab signed in to a new account.
      if (stateRef.current?.authEnabled) void refresh();
    };
    window.addEventListener(SESSION_ENDED, ended);
    window.addEventListener("focus", active);
    return () => {
      window.removeEventListener(SESSION_ENDED, ended);
      window.removeEventListener("focus", active);
    };
  }, [refresh]);

  // The data kept for the visit (lib/resource-cache.ts) belongs to one account. Whenever the session
  // is read and names a different account than the last time, or none (it expired, or ended in
  // another tab), everything kept is dropped, so nothing of one account can be drawn for another or
  // beside the signed-out demo. Signing in through the dialog also clears it (`announce`), and signing
  // out is a full page load.
  const account = !ready ? undefined : accountOf(state);
  const owner = draftOwner(state);
  useEffect(() => {
    if (account === undefined) return;
    try {
      discardForeignDraft(sessionStorage, owner);
    } catch {
      // Storage may be blocked. This must not interrupt a session change.
    }
    if (lastAccount.current !== undefined && lastAccount.current !== account) {
      // The server-rendered routes the router keeps for return visits (next.config.ts, staleTimes)
      // include the admin's, which is a 404 or a page depending on who asks.
      router.refresh();
    }
    lastAccount.current = account;
  }, [account, owner, router]);

  // A browser that is signed out keeps no model key: the session may have expired, or ended in
  // another tab, without `signOut` running here.
  useEffect(() => {
    if (ready && state?.authEnabled && !state.account) forgetModelKey();
  }, [ready, state]);

  const requireLogin = useCallback(async () => {
    const current = stateRef.current ?? (await refresh());
    // An unreadable auth state lets the action through; the server still refuses it without a session.
    if (!current || !current.authEnabled || current.account) return true;
    waiting.current?.(false);
    return new Promise<boolean>((resolve) => {
      waiting.current = resolve;
      setDialog({ landing: null });
    });
  }, [refresh]);

  const openLogin = useCallback((landing = "/tiers") => setDialog({ landing }), []);

  const openPasswordSettings = useCallback(() => {
    const owner = stateRef.current?.account;
    if (owner) setDialog({ landing: null, passwordOwner: owner });
  }, []);

  const applyIdentity = useCallback((account: Account) => {
    const current = stateRef.current;
    if (!current?.account || current.account.id !== account.id || account.profileVersion < current.account.profileVersion) return;
    readId.current += 1;
    stateRef.current = { ...current, account };
    setState(stateRef.current);
  }, []);

  function passwordChanged() {
    readId.current += 1;
    setSession({ authEnabled: true, authVersion: 2, account: null });
    forgetModelKey();
    clearDraft(sessionStorage);
    announce();
  }

  const finish = useCallback(
    async (ok: boolean, verified?: AuthState) => {
      const landing = dialog?.landing ?? null;
      setDialog(null);
      if (ok) {
        if (verified) {
          readId.current += 1;
          setSession(verified);
        } else {
          await refresh();
        }
        announce();
      }
      const resolve = waiting.current;
      waiting.current = null;
      resolve?.(ok);
      if (ok && landing) push(landing);
    },
    [dialog, refresh, push, setSession],
  );

  const signOut = useCallback(async () => {
    await logout();
    // The model key the applicant stored in this browser goes with the session.
    forgetModelKey();
    // An unsaved portfolio draft belongs to the account that made it, not to whoever logs in next.
    clearDraft(sessionStorage);
    // Drop the previous account’s in-memory page state when signing out.
    window.location.assign("/");
  }, []);

  const value = useMemo<AuthContext>(
    () => ({
      state,
      ready,
      gated: Boolean(state?.authEnabled && !state.account),
      requireLogin,
      openLogin,
      openPasswordSettings,
      applyIdentity,
      refresh,
      signOut,
    }),
    [state, ready, requireLogin, openLogin, openPasswordSettings, applyIdentity, refresh, signOut],
  );

  return (
    <Ctx.Provider value={value}>
      <Fragment key={visit}>{children}</Fragment>
      {dialog && (
        <LoginDialog
          passwordOwner={dialog.passwordOwner}
          onPasswordChanged={passwordChanged}
          onDone={(verified) => void finish(true, verified)}
          onCancel={() => void finish(false)}
        />
      )}
    </Ctx.Provider>
  );
}

/**
 * Render `children` only for someone who may see private data. In login mode a logged-out visitor sees
 * `fallback` (by default a short 登录后查看 panel); the children mount after login, so their reads start
 * with the session instead of a 401. Until the session is known it shows `pending`, which a page that
 * wraps its whole body passes with its own title, so the page keeps its frame while it waits.
 */
export function RequireAccount({
  children,
  what,
  fallback,
  pending,
}: {
  children: ReactNode;
  what: string;
  fallback?: ReactNode;
  pending?: ReactNode;
}) {
  const { ready, gated } = useAuth();
  if (!ready) return <>{pending ?? <LoadingPanel what={what} />}</>;
  if (gated) return <>{fallback ?? <LoginPrompt what={what} />}</>;
  return <>{children}</>;
}

export function LoginPrompt({ what }: { what: string }) {
  const { requireLogin } = useAuth();
  return (
    <section className="panel panel-pad section login-prompt" aria-label="需要登录">
      <h2 style={{ marginBottom: 6 }}>登录后查看{what}</h2>
      <div className="toolbar">
        <button type="button" className="btn btn-primary" onClick={() => void requireLogin()}>
          登录
        </button>
        <Link className="btn btn-text" href="/privacy">
          隐私政策
        </Link>
      </div>
    </section>
  );
}
