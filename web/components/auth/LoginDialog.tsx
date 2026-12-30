"use client";

import Link from "next/link";
import { useEffect, useRef, useState, type FormEvent } from "react";

import { ProfileForm } from "@/components/profile/ProfileForm";
import {
  type Account, type AuthState, AuthApiError, isPlausibleEmail, isSixDigits, normalizeEmail,
  fetchAuthState, passwordError, register, requestLoginCode, resetPassword, signInWithPassword, verifyLoginCode,
} from "@/lib/auth";
import { hasBasics } from "@/lib/assess";
import { loadProfile } from "@/lib/hooks/useAccountResources";
import type { Profile } from "@/lib/types";

type Mode = "password" | "login" | "register" | "reset";

export function LoginDialog({ passwordOwner, onPasswordChanged, onDone, onCancel }: {
  passwordOwner?: Account;
  onPasswordChanged: () => void;
  onDone: (verified?: AuthState) => void;
  onCancel: () => void;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  const [mode, setMode] = useState<Mode>(passwordOwner ? "reset" : "password");
  const [basics, setBasics] = useState<Profile | null>(null);
  const [email, setEmail] = useState(passwordOwner?.email ?? "");
  const [code, setCode] = useState("");
  const [password, setPassword] = useState("");
  const [confirm, setConfirm] = useState("");
  const [revealed, setRevealed] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [busy, setBusy] = useState<"send" | "submit" | null>(null);
  const [cooldown, setCooldown] = useState({ email: "", until: 0 });
  const [now, setNow] = useState(0);
  const codeInput = useRef<HTMLInputElement>(null);
  const address = normalizeEmail(email);
  const wait = address === cooldown.email ? Math.max(0, Math.ceil((cooldown.until - now) / 1000)) : 0;
  const signingIn = mode === "password" || mode === "login";
  const locked = Boolean(passwordOwner && mode === "reset");
  const title = signingIn ? "登录" : mode === "register" ? "注册" : locked && !passwordOwner?.hasPassword ? "设置密码" : "重置密码";

  useEffect(() => {
    const dialog = ref.current;
    if (dialog && !dialog.open) dialog.showModal();
    return () => dialog?.close();
  }, []);

  useEffect(() => {
    const target = mode === "password" ? "#login-password" : "#login-code";
    const name = ref.current?.querySelector<HTMLInputElement>("#login-email");
    if (!name?.value) name?.focus();
    else ref.current?.querySelector<HTMLInputElement>(target)?.focus();
  }, [mode]);

  useEffect(() => {
    if (!wait) return;
    const timer = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(timer);
  }, [wait]);

  function switchTo(next: Mode) {
    setMode(next);
    setError("");
    setNotice("");
    setPassword("");
    setConfirm("");
    setRevealed(false);
    setCode("");
  }

  function delay(seconds: number) {
    const start = Date.now();
    setNow(start);
    setCooldown({ email: address, until: start + seconds * 1000 });
  }

  function fail(e: unknown) {
    setError(e instanceof AuthApiError ? e.message : "网络连接失败，请重试。");
    if (e instanceof AuthApiError && e.retryAfter && e.code !== "password_limit") delay(e.retryAfter);
    if (e instanceof AuthApiError && ["too_many_attempts", "code_expired"].includes(e.code)) setCode("");
  }

  async function send() {
    if (busy || wait || mode === "password") return;
    if (!isPlausibleEmail(email)) return setError("请填写正确的邮箱地址。");
    setBusy("send");
    setError("");
    setNotice("");
    try {
      const sent = await requestLoginCode(address, mode);
      delay(sent.resendAfter);
      setCode("");
      setNotice("验证码已发送");
      // Move focus before unlocking the form. A deferred callback can steal the
      // next keystroke from the password field or a password manager.
      const active = document.activeElement;
      if (!(active instanceof HTMLInputElement) || active === codeInput.current) {
        codeInput.current?.focus();
      }
    } catch (e) {
      fail(e);
    } finally {
      setBusy(null);
    }
  }

  async function submit(event: FormEvent) {
    event.preventDefault();
    if (busy) return;
    if (!isPlausibleEmail(email)) return setError("请填写正确的邮箱地址。");
    if (mode !== "password" && !isSixDigits(code)) return setError("请输入 6 位验证码。");
    if (mode === "password" && !password) return setError("请输入密码。");
    if (!signingIn) {
      const problem = passwordError(password, confirm);
      if (problem) return setError(problem);
    }
    setBusy("submit");
    setError("");
    setNotice("");
    try {
      if (mode === "reset") {
        await resetPassword(address, code, password);
        onPasswordChanged();
        switchTo("password");
        setNotice("密码已更新，请重新登录。");
        return;
      }
      const result = mode === "register" ? await register(address, code, password)
        : mode === "login" ? await verifyLoginCode(address, code)
        : await signInWithPassword(address, password);
      setPassword("");
      setConfirm("");
      setCode("");
      const current = await fetchAuthState();
      if (!current.account || current.account.id !== result.account.id || current.account.email !== address) {
        setError("登录状态未保存，请重新登录。");
        return;
      }
      if (result.created) {
        const profile = await loadProfile().catch(() => null);
        if (profile && !hasBasics(profile)) {
          setBasics(profile);
          return;
        }
      }
      onDone(current);
    } catch (e) {
      fail(e);
    } finally {
      setBusy(null);
    }
  }

  const close = basics ? () => onDone() : onCancel;

  return (
    <dialog ref={ref} className={basics ? "dialog" : "dialog access-dialog"} aria-labelledby="login-title"
      onCancel={(e) => { e.preventDefault(); if (!busy) close(); }}>
      <div className="dialog-head">
        <h2 id="login-title">{basics ? "补充四项信息" : title}</h2>
        <button type="button" className="btn btn-text btn-small" disabled={!!busy} onClick={close}>关闭</button>
      </div>
      {basics ? (
        <div className="dialog-body">
          <ProfileForm initial={basics} mode="basics" idPrefix="basics" onSaved={() => onDone()} onSkip={() => onDone()} submitLabel="保存，继续" />
        </div>
      ) : (
        <form className="dialog-body" onSubmit={submit} noValidate>
          {signingIn && (
            <div className="uc-modes" role="group" aria-label="登录方式">
              <button type="button" aria-pressed={mode === "password"} disabled={!!busy} onClick={() => switchTo("password")}>密码登录</button>
              <button type="button" aria-pressed={mode === "login"} disabled={!!busy} onClick={() => switchTo("login")}>验证码登录</button>
            </div>
          )}
          <div className="access-field">
            <label className="label" htmlFor="login-email">邮箱</label>
            <input className="input" id="login-email" type="email" autoComplete="username" autoCapitalize="none"
              value={email} readOnly={locked || !!busy} maxLength={254} spellCheck={false}
              onChange={(e) => { setEmail(e.target.value); setCode(""); setNotice(""); setError(""); }} />
          </div>
          {mode !== "password" && (
            <div className="access-field">
              <label className="label" htmlFor="login-code">邮箱验证码</label>
              <div className="access-pair">
                <input ref={codeInput} id="login-code" className="input num" inputMode="numeric" autoComplete="one-time-code"
                  maxLength={6} placeholder="6 位数字" readOnly={!!busy} value={code}
                  onChange={(e) => setCode(e.target.value.replace(/\D/g, "").slice(0, 6))} />
                <button type="button" className="btn btn-secondary" disabled={!!busy || wait > 0} onClick={send}>
                  {busy === "send" ? "发送中…" : wait > 0 ? wait + " 秒后重发" : "发送验证码"}
                </button>
              </div>
            </div>
          )}
          {mode !== "login" && (
            <div className="access-field">
              <label className="label" htmlFor="login-password">{mode === "password" ? "密码" : mode === "register" ? "设置密码" : "新密码"}</label>
              <div className="access-secret">
                <input id="login-password" className="input" type={revealed ? "text" : "password"} value={password}
                  autoComplete={signingIn ? "current-password" : "new-password"} readOnly={!!busy} spellCheck={false}
                  placeholder={signingIn ? "" : "15–128 个字符"} onChange={(e) => setPassword(e.target.value)} />
                <button type="button" className="btn btn-text btn-small" aria-label={revealed ? "隐藏密码" : "显示密码"}
                  onClick={() => setRevealed((v) => !v)}>{revealed ? "隐藏" : "显示"}</button>
              </div>
            </div>
          )}
          {!signingIn && (
            <div className="access-field">
              <label className="label" htmlFor="login-confirm">确认密码</label>
              <input id="login-confirm" className="input" type="password" value={confirm} readOnly={!!busy}
                autoComplete="new-password" onChange={(e) => setConfirm(e.target.value)} />
            </div>
          )}
          {error ? <p className="negative small" role="alert">{error}</p> :
            notice ? <p className="muted small" role="status">{notice}</p> : null}
          <button type="submit" className="btn btn-primary dialog-submit" disabled={!!busy}>
            {busy === "submit" ? "提交中…" : title}
          </button>
          {signingIn ? (
            <div className="access-links">
              <button type="button" className="btn btn-text" disabled={!!busy} onClick={() => switchTo("register")}>注册账号</button>
              <button type="button" className="btn btn-text" disabled={!!busy} onClick={() => switchTo("reset")}>忘记密码</button>
            </div>
          ) : !locked && (
            <button type="button" className="btn btn-text" disabled={!!busy} onClick={() => switchTo("password")}>返回登录</button>
          )}
          {mode === "reset" ? <p className="muted small">密码更新后所有设备将退出登录。</p> :
            <Link className="muted small" href="/privacy" target="_blank" rel="noopener">隐私政策</Link>}
        </form>
      )}
    </dialog>
  );
}
