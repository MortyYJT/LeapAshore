"use client";

import Link from "next/link";
import { useEffect, useLayoutEffect, useRef, useState, type ChangeEvent } from "react";
import { AuthApiError, displayIdentity, updateIdentity } from "@/lib/auth";
import { toAvatarDataUrl } from "@/lib/avatar";
import { useAuth } from "@/components/auth/AuthProvider";
import {
  APPEARANCE_KEY,
  APPEARANCE_MODES,
  appearanceMode,
  applyThemeColor,
  resolveAppearance,
  type AppearanceMode,
} from "@/lib/pwa";

import { Icon } from "./Icon";
import { useInstall } from "./Install";
import { ModelKeySettingsPanel } from "./ModelKeySettings";
import { ReminderSettingsPanel } from "./ReminderSettings";

const COLORS = [{ id: "graphite", name: "默认" }] as const;
const MODE_LABELS: Record<AppearanceMode, string> = { system: "跟随系统", light: "浅色", dark: "深色" };
const MODES = APPEARANCE_MODES.map((id) => ({ id, label: MODE_LABELS[id] }));
const TABS = [
  { id: "profile", label: "个人资料" },
  { id: "appearance", label: "外观" },
  { id: "reminders", label: "提醒" },
  { id: "model", label: "模型密钥" },
  { id: "account", label: "账号" },
] as const;
/** Another part of the page asks for the settings dialog on one tab: `detail` is the tab's id. */
export const SETTINGS_EVENT = "leapashore-settings";
type Preferences = {
  name: string;
  avatar: string;
  mode: AppearanceMode;
  color: string;
};
const DEFAULTS: Preferences = {
  name: "",
  avatar: "",
  mode: "system",
  color: "graphite",
};

export function UserCenter() {
  const { state, ready, signOut, gated, openLogin, openPasswordSettings, refresh, applyIdentity } = useAuth();
  const { mode: installMode, install } = useInstall();
  const [prefs, setPrefs] = useState(DEFAULTS);
  const [loadedKey, setLoadedKey] = useState<string | null>(null);
  const [open, setOpen] = useState(false);
  const [tab, setTab] = useState("profile");
  const [message, setMessage] = useState("");
  const [uploading, setUploading] = useState(false);
  const [shown, setShown] = useState(false);
  const menu = useRef<HTMLDivElement>(null);
  const trigger = useRef<HTMLButtonElement>(null);
  const dialog = useRef<HTMLDialogElement>(null);
  const file = useRef<HTMLInputElement>(null);
  const tabs = useRef<HTMLDivElement>(null);
  const indicator = useRef<HTMLSpanElement>(null);
  const key = `leapashore:preferences:${state?.account?.email ?? "browser"}`;
  const owner = state?.account ?? null;
  const saved = displayIdentity(owner, loadedKey === key ? prefs : DEFAULTS);
  const name = owner ? saved.name || "申请者" : "未登录";
  const [draft, setDraft] = useState<{
    id: string; profileVersion: number; name: string; avatar: string;
  } | null>(null);
  const [saving, setSaving] = useState(false);
  const [conflict, setConflict] = useState(false);
  const editing = draft && owner && draft.id === owner.id ? draft : null;
  const photo = editing?.avatar ?? saved.avatar;
  const nickname = editing?.name ?? saved.name;
  const busy = saving || uploading;
  const editId = useRef(0);

  useEffect(() => {
    editId.current += 1;
    setDraft(null);
    setMessage("");
    setConflict(false);
  }, [owner?.id, shown]);

  function edit(fields: {name?: string; avatar?: string}) {
    if (!owner) return;
    setMessage("");
    setDraft({
      id: owner.id, profileVersion: editing?.profileVersion ?? owner.profileVersion,
      name: nickname, avatar: photo, ...fields,
    });
  }

  async function save() {
    if (!owner || busy) return;
    const revision = editId.current;
    setMessage("");
    setSaving(true);
    try {
      const changes = {
        ...(nickname.trim() !== (owner.displayName ?? "") || saved.localOnly ? {displayName: nickname.trim() || null} : {}),
        ...(photo !== (owner.avatar ?? "") || saved.localOnly ? {avatar: photo || null} : {}),
      };
      if (!Object.keys(changes).length) { setDraft(null); return; }
      const { account } = await updateIdentity(editing ?? owner, changes);
      applyIdentity(account);
      if (revision !== editId.current) return;
      if (saved.localOnly) setPrefs((p) => ({ ...p, name: "", avatar: "" }));
      setDraft(null);
      setMessage("已同步");
    } catch (e) {
      if (revision !== editId.current) return;
      if (e instanceof AuthApiError && e.status === 409) setConflict(true);
      if (e instanceof AuthApiError && e.status === 401) void refresh();
      setMessage(e instanceof AuthApiError ? e.message : "保存失败，请重试。");
    } finally {
      setSaving(false);
    }
  }

  useLayoutEffect(() => {
    const list = tabs.current;
    const highlight = indicator.current;
    const selected = list?.querySelector<HTMLElement>('[aria-selected="true"]');
    if (!list || !highlight || !selected) return;

    const position = () => {
      if (!selected.offsetWidth) return;
      highlight.style.width = `${selected.offsetWidth}px`;
      highlight.style.height = `${selected.offsetHeight}px`;
      highlight.style.translate = `${selected.offsetLeft}px ${selected.offsetTop}px`;
      list.dataset.positioned = "true";
    };
    position();
    const observer = new ResizeObserver(position);
    observer.observe(list);
    return () => observer.disconnect();
  }, [tab]);

  useEffect(() => {
    setLoadedKey(null);
    // Preferences are kept per account, so nothing is read (or applied) until the session is known:
    // reading the signed-out copy first would flash its theme before the account's.
    if (!ready) return;
    try {
      const raw = JSON.parse(localStorage.getItem(key) || "null");
      setPrefs({
        name: typeof raw?.name === "string" ? raw.name.slice(0, 30) : "",
        avatar:
          typeof raw?.avatar === "string" &&
          /^data:image\/(?:webp|png|jpeg);base64,/.test(raw.avatar)
            ? raw.avatar
            : "",
        mode: appearanceMode(raw?.mode),
        color: COLORS.some((c) => c.id === raw?.color) ? raw.color : "graphite",
      });
    } catch {
      setPrefs(DEFAULTS);
    }
    setLoadedKey(key);
  }, [key, ready]);

  useEffect(() => {
    if (loadedKey !== key) return;
    try {
      localStorage.setItem(key, JSON.stringify(prefs));
      localStorage.setItem(APPEARANCE_KEY, prefs.mode);
    } catch {
      setMessage("浏览器存储空间不足，偏好暂未保存。请移除头像后重试。");
    }
    const media = window.matchMedia("(prefers-color-scheme: dark)");
    const apply = () => {
      // Following the system, an OS switch between light and dark lands here without a reload.
      const appearance = resolveAppearance(prefs.mode, media.matches);
      document.documentElement.dataset.appearance = appearance;
      document.documentElement.dataset.accent = prefs.color;
      // The browser's own bars (and an installed window's title bar) follow the switch too.
      applyThemeColor(appearance);
    };
    apply();
    media.addEventListener("change", apply);
    return () => media.removeEventListener("change", apply);
  }, [prefs, loadedKey, key]);

  useEffect(() => {
    if (!open) return;
    const pointer = (e: PointerEvent) => {
      if (!menu.current?.contains(e.target as Node)) setOpen(false);
    };
    const keyboard = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        e.stopPropagation();
        setOpen(false);
        trigger.current?.focus();
      }
    };
    document.addEventListener("pointerdown", pointer);
    document.addEventListener("keydown", keyboard);
    return () => {
      document.removeEventListener("pointerdown", pointer);
      document.removeEventListener("keydown", keyboard);
    };
  }, [open]);

  function settings(next = "profile") {
    trigger.current?.focus();
    setOpen(false);
    setTab(next);
    if (owner) void refresh();
    setMessage("");
    if (!dialog.current?.open) dialog.current?.showModal();
    setShown(true);
  }
  const openSettings = useRef(settings);
  openSettings.current = settings;
  useEffect(() => {
    const show = (event: Event) => {
      const wanted = (event as CustomEvent<string>).detail;
      openSettings.current(TABS.some((item) => item.id === wanted) ? wanted : "profile");
    };
    window.addEventListener(SETTINGS_EVENT, show);
    return () => window.removeEventListener(SETTINGS_EVENT, show);
  }, []);
  /** From the settings row, where the status line under the panel can say how it went. */
  async function installApp() {
    if ((await install()) === "accepted") setMessage("已安装，可以从桌面或主屏幕打开。");
  }
  async function upload(e: ChangeEvent<HTMLInputElement>) {
    const selected = e.target.files?.[0];
    e.target.value = "";
    if (!selected) return;
    if (
      !["image/jpeg", "image/png", "image/webp"].includes(selected.type) ||
      selected.size > 5 * 1024 * 1024
    ) {
      setMessage("请选择 5 MB 以内的 JPG、PNG 或 WebP 图片。");
      return;
    }
    const revision = editId.current;
    setUploading(true);
    try {
      const url = await toAvatarDataUrl(selected);
      if (revision === editId.current) edit({ avatar: url });
    } catch {
      if (revision === editId.current) setMessage("图片读取失败。");
    } finally {
      setUploading(false);
    }
  }
  function avatar(large = false) {
    const image = large ? photo : saved.avatar;
    return (
      <span className={`uc-avatar${large ? " uc-avatar-large" : ""}`}>
        {image ? (
          <img src={image} alt="用户头像" />
        ) : (
          <svg
            viewBox="0 0 24 24"
            fill="none"
            stroke="currentColor"
            strokeWidth="1.5"
            aria-hidden="true"
          >
            <circle cx="12" cy="8" r="4" />
            <path d="M4 21v-2a8 8 0 0 1 16 0v2" />
          </svg>
        )}
      </span>
    );
  }

  return (
    <div className="user-center" ref={menu}>
      <button
        className="uc-trigger"
        ref={trigger}
        aria-label={`${name}，我的，打开用户菜单`}
        aria-expanded={open}
        aria-controls="user-menu"
        onClick={() => setOpen((v) => !v)}
      >
        {avatar()}
        <span className="uc-name">{name}</span>
      </button>
      <div className="uc-menu" id="user-menu" aria-label="用户菜单" data-open={open} inert={!open}>
        <div className="uc-identity">
          {avatar()}
          <div>
            <strong>{name}</strong>
            {state?.account?.email && <p>{state.account.email}</p>}
          </div>
        </div>
        <div className="uc-menu-group">
          <Link href="/me#background" onClick={() => setOpen(false)}>
            申请背景
          </Link>
          <Link href="/materials" onClick={() => setOpen(false)}>
            材料
          </Link>
        </div>
        <div className="uc-menu-group">
          {saved.localOnly && <button onClick={() => settings()}>同步本机资料</button>}
          <button onClick={() => settings()}>设置</button>
          {installMode !== "none" && (
            <button
              onClick={() => {
                // Where the browser has a dialog, open it; on iOS the steps are in the settings.
                if (installMode === "ios") return settings("appearance");
                setOpen(false);
                void install();
              }}
            >
              安装应用
            </button>
          )}
        </div>
        {gated && (
          <div className="uc-menu-group">
            <button
              onClick={() => {
                setOpen(false);
                openLogin(window.location.pathname);
              }}
            >
              登录
            </button>
          </div>
        )}
        {state?.account && (
          <div className="uc-menu-group">
            <button
              onClick={() => {
                setOpen(false);
                void signOut().catch(() => {
                  settings("account");
                  setMessage("退出失败，请稍后重试。");
                });
              }}
            >
              退出登录
            </button>
          </div>
        )}
      </div>
      <dialog
        className="uc-dialog"
        ref={dialog}
        aria-labelledby="uc-title"
        onClose={() => setShown(false)}
        onClick={(e) => {
          if (e.target === dialog.current) {
            const r = dialog.current.getBoundingClientRect();
            if (
              e.clientX < r.left ||
              e.clientX > r.right ||
              e.clientY < r.top ||
              e.clientY > r.bottom
            )
              dialog.current.close();
          }
        }}
      >
        <div className="uc-settings">
          <aside className="uc-sidebar">
            <h2 id="uc-title">设置</h2>
            <div role="tablist" aria-label="设置分类" ref={tabs}>
              <span className="uc-tab-indicator" aria-hidden="true" ref={indicator} />
              {TABS.map((item) => (
                <button
                  key={item.id}
                  role="tab"
                  id={`uc-tab-${item.id}`}
                  aria-controls={`uc-panel-${item.id}`}
                  aria-selected={tab === item.id}
                  tabIndex={tab === item.id ? 0 : -1}
                  onClick={() => {
                    setTab(item.id);
                    setMessage("");
                  }}
                  onKeyDown={(e) => {
                    const ids = TABS.map((each) => each.id);
                    if (
                      [
                        "ArrowDown",
                        "ArrowRight",
                        "ArrowLeft",
                        "ArrowUp",
                        "Home",
                        "End",
                      ].includes(e.key)
                    ) {
                      e.preventDefault();
                      const i =
                        e.key === "Home"
                          ? 0
                          : e.key === "End"
                            ? ids.length - 1
                            : (ids.indexOf(tab as (typeof ids)[number]) +
                                (["ArrowDown", "ArrowRight"].includes(e.key)
                                  ? 1
                                  : ids.length - 1)) %
                              ids.length;
                      setTab(ids[i]);
                      document.getElementById(`uc-tab-${ids[i]}`)?.focus();
                    }
                  }}
                >
                  {item.label}
                </button>
              ))}
            </div>
          </aside>
          <div className="uc-content">
            <button
              className="icon-button uc-close"
              aria-label="关闭设置"
              onClick={() => dialog.current?.close()}
            >
              <Icon name="close" />
            </button>
            <section
              id="uc-panel-profile"
              role="tabpanel"
              aria-labelledby="uc-tab-profile"
              hidden={tab !== "profile"}
            >
              <h2>个人资料</h2>
              {owner ? (
                <>
                  <div className="uc-photo" style={{ marginTop: 24 }}>
                    {avatar(true)}
                    <div>
                      <button type="button" className="btn btn-secondary" disabled={busy} onClick={() => file.current?.click()}>
                        {uploading ? "正在处理…" : "更换头像"}
                      </button>
                      <button type="button" className="btn btn-text" disabled={!photo || busy} onClick={() => edit({avatar: ""})}>
                        移除
                      </button>
                      <input ref={file} type="file" accept="image/jpeg,image/png,image/webp" hidden onChange={upload} />
                    </div>
                  </div>
                  <label className="uc-field">
                    昵称
                    <input className="input" value={nickname} maxLength={30} autoComplete="nickname" disabled={busy}
                      onChange={(e) => edit({name: e.target.value})} />
                  </label>
                  <div className="toolbar" style={{ marginTop: 20 }}>
                    {conflict ? (
                      <button type="button" className="btn btn-secondary" onClick={async () => {
                        await refresh();
                        setDraft(null);
                        setConflict(false);
                        setMessage("");
                      }}>重新载入</button>
                    ) : (
                      <button type="button" className="btn btn-primary" disabled={busy || (!editing && !saved.localOnly)} onClick={save}>
                        {saving ? "同步中…" : saved.localOnly ? "同步到账号" : "保存"}
                      </button>
                    )}
                    {editing && !conflict && <button type="button" className="btn btn-text" disabled={busy}
                      onClick={() => { setDraft(null); setMessage(""); }}>取消</button>}
                  </div>
                </>
              ) : (
                <button className="btn btn-primary" style={{marginTop: 20}} onClick={() => {
                  dialog.current?.close();
                  openLogin(window.location.pathname);
                }}>登录</button>
              )}
            </section>
            <section
              id="uc-panel-appearance"
              role="tabpanel"
              aria-labelledby="uc-tab-appearance"
              hidden={tab !== "appearance"}
            >
              <h2>外观</h2>
              <p className="uc-description">选择适合你的工作空间。</p>
              <div className="uc-row">
                <div>
                  <h3>显示模式</h3>
                  <p className="uc-hint">跟随系统时，电脑或手机换深浅色，这里一起换。</p>
                </div>
                <div className="uc-modes" role="group" aria-label="显示模式">
                  {MODES.map((mode) => (
                    <button
                      key={mode.id}
                      type="button"
                      aria-pressed={prefs.mode === mode.id}
                      onClick={() => setPrefs((p) => ({ ...p, mode: mode.id }))}
                    >
                      {mode.label}
                    </button>
                  ))}
                </div>
              </div>
              <p className="uc-hint">修改即时生效，自动保存。</p>
              <button
                className="btn btn-text"
                onClick={() =>
                  setPrefs((p) => ({ ...p, mode: "system", color: "graphite" }))
                }
              >
                恢复默认外观
              </button>
              {installMode !== "none" && (
                <div className="uc-row uc-row-install">
                  <div>
                    <h3>{installMode === "ios" ? "添加到主屏幕" : "安装到这台设备"}</h3>
                    {installMode === "ios" ? (
                      <p className="uc-hint">
                        在 Safari 里打开这个页面，点
                        <Icon name="share" className="uc-inline-icon" />
                        「分享」，再选「添加到主屏幕」。之后从主屏幕打开，没有地址栏。需要联网，不存离线副本。
                      </p>
                    ) : (
                      <p className="uc-hint">
                        之后从桌面或主屏幕打开，单独一个窗口，没有地址栏。需要联网，不存离线副本。
                      </p>
                    )}
                  </div>
                  {installMode === "prompt" && (
                    <button className="btn btn-secondary" onClick={() => void installApp()}>
                      安装
                    </button>
                  )}
                </div>
              )}
            </section>
            <section
              id="uc-panel-reminders"
              role="tabpanel"
              aria-labelledby="uc-tab-reminders"
              hidden={tab !== "reminders"}
            >
              <h2>截止提醒</h2>
              <ReminderSettingsPanel active={shown && tab === "reminders"} report={setMessage} />
            </section>
            <section
              id="uc-panel-model"
              role="tabpanel"
              aria-labelledby="uc-tab-model"
              hidden={tab !== "model"}
            >
              <h2>模型密钥</h2>
              <ModelKeySettingsPanel report={setMessage} close={() => dialog.current?.close()} />
            </section>
            <section
              id="uc-panel-account"
              role="tabpanel"
              aria-labelledby="uc-tab-account"
              hidden={tab !== "account"}
            >
              <h2>账号</h2>
              <div className="uc-row">
                <div>
                  <h3>{state?.account ? "登录邮箱" : "未登录"}</h3>
                  <p className="uc-hint">
                    {state?.account?.email ?? "尚未登录账号。"}
                  </p>
                </div>
              </div>
              {owner && <div className="uc-row">
                <h3>登录密码</h3>
                <button type="button" className="btn btn-secondary" onClick={() => {
                  dialog.current?.close();
                  openPasswordSettings();
                }}>{owner.hasPassword ? "修改密码" : "设置密码"}</button>
              </div>}
              <div className="uc-row">
                <div>
                  <h3>隐私政策</h3>
                  <p className="uc-hint">了解个人资料和材料如何使用。</p>
                </div>
                <Link
                  href="/privacy"
                  className="btn btn-secondary"
                  onClick={() => dialog.current?.close()}
                >
                  查看
                </Link>
              </div>
              {state?.account && (
                <details className="uc-advanced">
                  <summary>账号高级操作</summary>
                  <p className="uc-hint">
                    注销会永久删除账号的背景、材料和规划。
                  </p>
                  <Link
                    className="btn btn-text negative"
                    href="/me#account"
                    onClick={() => dialog.current?.close()}
                  >
                    管理和注销账号
                  </Link>
                </details>
              )}
            </section>
            <p className="uc-status" role="status">
              {message}
            </p>
          </div>
        </div>
      </dialog>
    </div>
  );
}
