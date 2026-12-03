import CurrentUser from "@/models/CurrentUser";
import HTTP from "@/utility/HTTP";
import LStorage, { StorageKeys } from "@/utility/storage/Local";
import Logger from "@/utility/Logger";
import ToastManager from "@/utility/Toast";
import { StorageMetadata } from "@/utility/storage/utilities/Types";

const log = new Logger("SettingsSync");

type SyncGroup = "Theme" | "Posts" | "Site";

function syncKeyPart (name: string): string {
  return name.replace(/([a-z0-9])([A-Z])/g, "$1_$2").toLowerCase();
}

// Derived from Local.ts's StorageKeys `sync: true` fields, so a syncable setting is
// declared in exactly one place. The backend key is deterministic from its path
// (Theme.Main -> theme_main) and must match UserSetting::ALLOWED_SETTINGS.
const SYNCED_BY_KEY: Record<string, { label: SyncGroup; name: string }> = {};
const KEY_BY_PATH: Record<string, string> = {};

for (const label of ["Theme", "Posts", "Site"] as const) {
  for (const [name, contents] of Object.entries(StorageKeys[label] ?? {})) {
    if (typeof contents !== "object" || contents === null || !(contents as StorageMetadata).sync) continue;

    const key = `${syncKeyPart(label)}_${syncKeyPart(name)}`;
    SYNCED_BY_KEY[key] = { label, name };
    KEY_BY_PATH[`${label}.${name}`] = key;
  }
}

export const SYNCED_SETTING_KEYS = Object.freeze(Object.keys(SYNCED_BY_KEY));

const LOCK_NAME = "e6.settings-sync";

// 401 (session revoked), 403 (logged out, CSRF, deleted account, or a key this backend
// doesn't know) and 409 (the page's account no longer matches the session) all mean this
// page can't trust its view of the account, so they fail closed: no rollback, no apply.
function isStaleSessionStatus (status: number): boolean {
  return status === 401 || status === 403 || status === 409;
}

// Reconciliation has to be serialized across tabs (see sync()). Without Web Locks there's
// no safe way to do that, so syncing is off in both directions and settings stay local.
function hasWebLocks (): boolean {
  return typeof navigator.locks?.request === "function";
}

function freshToken (): string {
  return `${Date.now().toString(36)}-${Math.random().toString(36).slice(2)}`;
}

// The cache is dirty while DirtyToken differs from ReconciledToken. Local changes only ever
// rotate DirtyToken, and a reconciliation only ever sets ReconciledToken to the DirtyToken
// it saw before its GET, so no interleaving of tabs can make a change look reconciled.
// (Clearing a shared boolean can't do that: it's a read followed by a write.)
function markDirty (): void {
  LStorage.Sync.DirtyToken = freshToken();
}

function isDirty (): boolean {
  return LStorage.Sync.DirtyToken !== LStorage.Sync.ReconciledToken;
}

// All writes share one chain, so the server applies them in the order they were made.
let tail: Promise<void> = Promise.resolve();
let writeSeq = 0;
const latestSeq = new Map<string, number>();
// Rollback target per key with unsettled writes: the value before the first of them,
// or the newest one the server has since confirmed.
const base = new Map<string, unknown>();
// A key's write that is queued but not yet sent. Further changes replace its value
// rather than queueing more requests, so each key has at most one in flight and one waiting.
const waiting = new Map<string, { value: unknown; seq: number }>();

/**
 * Records a local change to a setting and, for a logged-in user, queues it for the server.
 * `value` must be the typed value the user picked, not one re-read from shared storage.
 */
function notifyLocalChange (label: string, name: string, value: unknown, previousValue: unknown): Promise<void> {
  const key = KEY_BY_PATH[`${label}.${name}`];
  if (!key || !LStorage.provider.isAvailable) return Promise.resolve();

  markDirty(); // Guests and lock-less browsers too, so the next synced load re-fetches
  if (CurrentUser.is.anonymous || !hasWebLocks()) return Promise.resolve();

  const seq = ++writeSeq;
  latestSeq.set(key, seq);
  if (!base.has(key)) base.set(key, previousValue);

  const queued = waiting.has(key);
  waiting.set(key, { value, seq });
  if (queued) return tail; // The waiting write will send this value instead

  const userId = CurrentUser.id;
  tail = tail
    .then(() => {
      const next = waiting.get(key);
      waiting.delete(key);
      return performPatch(key, label as SyncGroup, name, next.value, next.seq, userId);
    })
    .catch((e) => log.error("Unexpected settings write failure:", e));
  return tail;
}

async function performPatch (key: string, label: SyncGroup, name: string, value: unknown, seq: number, userId: number): Promise<void> {
  let status = 0;
  try {
    const response = await HTTP.request("/user_settings.json", {
      method: "PATCH",
      params: { expected_user_id: userId },
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ settings: { [key]: value } }),
    });

    if (response.ok) {
      if (latestSeq.get(key) === seq) base.delete(key);
      else base.set(key, value); // The server has this one; a newer write is still queued
      return;
    }
    status = response.status;
    log.error(`Failed to save setting "${key}": ${status}`);
  } catch (e) {
    log.error(`Failed to save setting "${key}":`, e);
  }

  if (latestSeq.get(key) !== seq) return; // A newer write for this setting settles it

  if (isStaleSessionStatus(status)) {
    base.delete(key);
    markDirty();
    ToastManager.alert("Your session has changed. Please reload the page to continue.");
    return;
  }

  const target = base.get(key);
  base.delete(key);
  if (LStorage[label][name] === value) LStorage[label][name] = target; // Unless another tab moved it on
  markDirty();
  ToastManager.alert("Failed to save your setting. Please try again.");
}

/** Waits for every queued write, including ones queued while waiting. */
async function drain (): Promise<void> {
  let current: Promise<void>;
  do {
    current = tail;
    await current;
  } while (current !== tail);
}

// Runs under the cross-tab lock, so these checks and writes can't interleave with another
// tab's reconciliation. Returns whether any setting changed.
function reconcile (userId: number, settings: Record<string, unknown>, revision: number, tokenAtStart: string): boolean {
  if (LStorage.Sync.DirtyToken !== tokenAtStart) {
    log.log("Discarding settings fetched while a setting changed");
    return false;
  }
  // Revisions are only comparable within one account
  if (LStorage.Sync.UserID === userId && revision < LStorage.Sync.Revision) {
    log.log("Discarding a stale settings response");
    return false;
  }

  // Mark the cache as mid-reconciliation first, so an interruption can't leave partial
  // values or metadata looking synced, or one account's revision under another's id
  LStorage.Sync.ReconciledToken = freshToken();
  LStorage.Sync.UserID = -1;

  let changed = false;
  for (const [key, { label, name }] of Object.entries(SYNCED_BY_KEY)) {
    if (!(key in settings)) continue; // The server has no opinion on this one
    if (LStorage[label][name] === settings[key]) continue;

    LStorage[label][name] = settings[key];
    changed = true;
  }

  LStorage.Sync.Revision = revision;
  LStorage.Sync.UserID = userId;
  LStorage.Sync.ReconciledToken = tokenAtStart;
  return changed;
}

async function sync (): Promise<void> {
  if (CurrentUser.is.anonymous || !LStorage.provider.isAvailable || !hasWebLocks()) return;

  const userId = CurrentUser.id;
  if (!isDirty() && LStorage.Sync.UserID === userId && LStorage.Sync.Revision === CurrentUser.settingsRevision) {
    log.log("Settings already in sync");
    return;
  }

  try {
    const tokenAtStart = LStorage.Sync.DirtyToken;
    const response = await HTTP.get("/user_settings.json", { expected_user_id: userId });
    if (isStaleSessionStatus(response.status)) {
      markDirty();
      return;
    }
    if (!response.ok) throw new Error(`Request failed: ${response.status}`);

    const data = await response.json() as { settings: Record<string, unknown>; settings_revision: number };

    // The lock is only taken once the response is in, never across the request
    const changed = await navigator.locks.request(LOCK_NAME, () => reconcile(userId, data.settings || {}, data.settings_revision, tokenAtStart));
    if (!changed) return;

    // Some page JS read the old values before this could run. Reload once this tab's own
    // writes have settled, so the reload can't abort one the user believes was saved.
    await drain();
    window.location.reload();
  } catch (e) {
    log.error("Failed to sync settings:", e); // Nothing was recorded; the next page load retries
  }
}

const SettingsSync = { sync, notifyLocalChange };
export default SettingsSync;
