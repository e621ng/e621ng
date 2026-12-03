import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { jsonResponse, setSiteData, tick } from "../helpers";

vi.mock("@/utility/Toast", () => ({ default: { alert: vi.fn() } }));

const SESSION_TOAST = "Your session has changed. Please reload the page to continue.";
const FAILURE_TOAST = "Failed to save your setting. Please try again.";

/** A fresh page: new module instances over the shared localStorage, like another tab or load. */
async function loadPage () {
  vi.resetModules();
  return {
    SettingsSync: (await import("@/core/SettingsSync")).default,
    LStorage: (await import("@/utility/storage/Local")).default,
    Toast: (await import("@/utility/Toast")).default,
  };
}

/** A promise plus its resolver, for controlling exactly when a mocked fetch call settles. */
function deferred<T> () {
  let resolve!: (value: T) => void;
  const promise = new Promise<T>((res) => { resolve = res; });
  return { promise, resolve };
}

function fetchMock (): ReturnType<typeof vi.fn> {
  return fetch as unknown as ReturnType<typeof vi.fn>;
}

function setLoggedInUser (id: number, settingsRevision: number): void {
  setSiteData("site-user", { id, settings_revision: settingsRevision });
}

/** Sync metadata as a previous page load would have left it. */
function setSyncMetadata (uid: number, rev: number, { dirty = false } = {}): void {
  localStorage.setItem("e6.sync.uid", String(uid));
  localStorage.setItem("e6.sync.rev", String(rev));
  localStorage.setItem("e6.sync.dtoken", "t0");
  localStorage.setItem("e6.sync.rtoken", dirty ? "older" : "t0");
}

function isDirty (): boolean {
  return (localStorage.getItem("e6.sync.dtoken") ?? "") !== (localStorage.getItem("e6.sync.rtoken") ?? "");
}

function serverSettings (settings: Record<string, unknown>, revision: number) {
  return jsonResponse({ settings, settings_revision: revision });
}

function patchBodies (): Record<string, unknown>[] {
  return fetchMock().mock.calls
    .filter(([, init]) => init?.method === "PATCH")
    .map(([, init]) => JSON.parse(init.body).settings);
}

function getCalls (): string[] {
  return fetchMock().mock.calls.filter(([, init]) => !init?.method || init.method === "GET").map(([url]) => url);
}

function stubReload (): ReturnType<typeof vi.fn> {
  const reload = vi.fn();
  vi.stubGlobal("location", { ...window.location, reload });
  return reload;
}

/** Same-origin Web Locks stand-in: one queue per page set, like the real cross-tab lock. */
function installLocks () {
  let chain: Promise<unknown> = Promise.resolve();
  const lock = { held: false };
  const request = vi.fn((_name: string, callback: () => unknown) => {
    const run = chain.then(async () => {
      lock.held = true;
      try {
        return await callback();
      } finally {
        lock.held = false;
      }
    });
    chain = run.catch(() => undefined);
    return run;
  });
  Object.defineProperty(navigator, "locks", { value: { request }, configurable: true });
  return { lock, request };
}

function removeLocks (): void {
  delete (navigator as unknown as Record<string, unknown>).locks;
}

beforeEach(() => {
  vi.stubGlobal("fetch", vi.fn());
  installLocks();
});

afterEach(() => {
  removeLocks();
});

describe("SettingsSync", () => {
  it("syncs exactly the settings declared with `sync: true`, matching the backend allowlist", async () => {
    const { SYNCED_SETTING_KEYS } = await import("@/core/SettingsSync");

    expect(new Set(SYNCED_SETTING_KEYS)).toEqual(new Set([
      "theme_main",
      "theme_extra",
      "theme_palette",
      "theme_font",
      "theme_navbar",
      "theme_gestures",
      "theme_sticky_header",
      "theme_logo",
      "posts_wiki_excerpt",
      "posts_sticky_search",
      "posts_autocomplete_cache",
      "posts_video_player",
      "posts_video_auto_play",
      "site_events",
      "site_time_switch",
    ]));
  });

  describe("page load", () => {
    it("does not contact the server for guests", async () => {
      setSiteData("site-user", { is: { anonymous: true } });
      const { SettingsSync } = await loadPage();

      await SettingsSync.sync();

      expect(fetch).not.toHaveBeenCalled();
    });

    it("makes no request when the cache is clean and matches the page's account and revision", async () => {
      setSyncMetadata(5, 3);
      setLoggedInUser(5, 3);
      const { SettingsSync } = await loadPage();

      await SettingsSync.sync();

      expect(fetch).not.toHaveBeenCalled();
    });

    it("applies a cross-device change, records the revision and reloads once without looping", async () => {
      const reload = stubReload();
      setSyncMetadata(5, 3);
      setLoggedInUser(5, 4);
      fetchMock().mockResolvedValue(serverSettings({ posts_video_player: "native" }, 4));

      const first = await loadPage();
      await first.SettingsSync.sync();

      expect(getCalls()).toEqual(["/user_settings.json?expected_user_id=5"]);
      expect(first.LStorage.Posts.VideoPlayer).toBe("native");
      expect(localStorage.getItem("e6.sync.uid")).toBe("5");
      expect(localStorage.getItem("e6.sync.rev")).toBe("4");
      expect(isDirty()).toBe(false);
      expect(reload).toHaveBeenCalledOnce();

      const afterReload = await loadPage();
      await afterReload.SettingsSync.sync();
      expect(fetch).toHaveBeenCalledOnce();
    });

    it("fetches for a different account even when the revision number matches", async () => {
      setSyncMetadata(5, 3);
      setLoggedInUser(9, 3);
      fetchMock().mockResolvedValue(serverSettings({}, 3));
      const { SettingsSync } = await loadPage();

      await SettingsSync.sync();

      expect(getCalls()).toEqual(["/user_settings.json?expected_user_id=9"]);
      expect(localStorage.getItem("e6.sync.uid")).toBe("9");
    });

    it("keeps local preferences the server has no value for, without reloading", async () => {
      const reload = stubReload();
      localStorage.setItem("e6.posts.video_player", "native");
      setSyncMetadata(5, 0);
      setLoggedInUser(5, 1);
      fetchMock().mockResolvedValue(serverSettings({}, 1));
      const { SettingsSync, LStorage } = await loadPage();

      await SettingsSync.sync();

      expect(LStorage.Posts.VideoPlayer).toBe("native");
      expect(localStorage.getItem("e6.sync.rev")).toBe("1");
      expect(reload).not.toHaveBeenCalled();
    });

    it("applies an explicit default from the server over a non-default local value", async () => {
      const reload = stubReload();
      localStorage.setItem("e6.posts.video_player", "native");
      setSyncMetadata(5, 1);
      setLoggedInUser(5, 2);
      fetchMock().mockResolvedValue(serverSettings({ posts_video_player: "custom" }, 2));
      const { SettingsSync, LStorage } = await loadPage();

      await SettingsSync.sync();

      expect(LStorage.Posts.VideoPlayer).toBe("custom");
      expect(reload).toHaveBeenCalledOnce();
    });

    it.each([
      ["a server error", () => jsonResponse({}, { status: 500 })],
      ["a network error", () => Promise.reject(new TypeError("offline"))],
    ])("leaves the sync metadata alone after %s", async (_label, respond) => {
      const reload = stubReload();
      setSyncMetadata(5, 3, { dirty: true });
      setLoggedInUser(5, 4);
      fetchMock().mockImplementation(respond);
      const { SettingsSync } = await loadPage();

      await SettingsSync.sync();

      expect(localStorage.getItem("e6.sync.rev")).toBe("3");
      expect(localStorage.getItem("e6.sync.rtoken")).toBe("older");
      expect(reload).not.toHaveBeenCalled();
    });

    it.each([401, 403, 409])("applies nothing and marks the cache dirty when the GET returns %s", async (status) => {
      setSyncMetadata(5, 3);
      setLoggedInUser(5, 4);
      fetchMock().mockResolvedValue(jsonResponse({}, { status }));
      const { SettingsSync, LStorage } = await loadPage();

      await SettingsSync.sync();

      expect(LStorage.Posts.VideoPlayer).toBe("custom");
      expect(localStorage.getItem("e6.sync.rev")).toBe("3");
      expect(isDirty()).toBe(true);
    });
  });

  describe("writes", () => {
    it("marks the cache dirty and PATCHes the change, without advancing the revision", async () => {
      setSyncMetadata(5, 3);
      setLoggedInUser(5, 3);
      fetchMock().mockResolvedValue(serverSettings({ posts_video_player: "native" }, 4));
      const { SettingsSync } = await loadPage();

      await SettingsSync.notifyLocalChange("Posts", "VideoPlayer", "native", "custom");

      const [[url, init]] = fetchMock().mock.calls;
      expect(url).toBe("/user_settings.json?expected_user_id=5");
      expect(init.method).toBe("PATCH");
      expect(patchBodies()).toEqual([{ posts_video_player: "native" }]);
      expect(localStorage.getItem("e6.sync.rev")).toBe("3");
      expect(isDirty()).toBe(true);
    });

    it("sends an explicitly chosen default value", async () => {
      setLoggedInUser(5, 3);
      fetchMock().mockResolvedValue(serverSettings({}, 4));
      const { SettingsSync } = await loadPage();

      await SettingsSync.notifyLocalChange("Posts", "VideoPlayer", "custom", "native");

      expect(patchBodies()).toEqual([{ posts_video_player: "custom" }]);
    });

    it("ignores settings that aren't declared as synced", async () => {
      setLoggedInUser(5, 3);
      const { SettingsSync } = await loadPage();

      await SettingsSync.notifyLocalChange("Posts", "Fullscreen", true, false);

      expect(fetch).not.toHaveBeenCalled();
      expect(isDirty()).toBe(false);
    });

    it("coalesces changes made while a write is in flight, keeping order and the picked values", async () => {
      setLoggedInUser(5, 3);
      const first = deferred<unknown>();
      fetchMock()
        .mockImplementationOnce(() => first.promise)
        .mockResolvedValue(serverSettings({}, 9));
      const { SettingsSync } = await loadPage();

      SettingsSync.notifyLocalChange("Theme", "Logo", "a", "pride");
      await tick(); // Sent
      for (const logo of ["b", "c", "d"]) SettingsSync.notifyLocalChange("Theme", "Logo", logo, "pride");
      SettingsSync.notifyLocalChange("Theme", "Extra", "stars", "hexagon");
      const last = SettingsSync.notifyLocalChange("Theme", "Logo", "e", "pride");
      localStorage.setItem("theme-logo", "other-tab"); // Never read back for sending
      await tick();

      expect(fetch).toHaveBeenCalledOnce();
      first.resolve(serverSettings({}, 7));
      await last;

      expect(patchBodies()).toEqual([
        { theme_logo: "a" },
        { theme_logo: "e" },
        { theme_extra: "stars" },
      ]);
    });

    it("keeps one write per key waiting during a sustained burst, not a fixed number of requests", async () => {
      setLoggedInUser(5, 3);
      const responses = [deferred<unknown>(), deferred<unknown>()];
      fetchMock()
        .mockImplementationOnce(() => responses[0].promise)
        .mockImplementationOnce(() => responses[1].promise)
        .mockResolvedValue(serverSettings({}, 9));
      const { SettingsSync } = await loadPage();

      SettingsSync.notifyLocalChange("Theme", "Logo", "a", "pride");
      await tick();
      SettingsSync.notifyLocalChange("Theme", "Logo", "b", "a");
      SettingsSync.notifyLocalChange("Theme", "Logo", "c", "b");
      responses[0].resolve(serverSettings({}, 4));
      await tick(); // "c" goes out
      SettingsSync.notifyLocalChange("Theme", "Logo", "d", "c");
      const last = SettingsSync.notifyLocalChange("Theme", "Logo", "e", "d");
      responses[1].resolve(serverSettings({}, 5));
      await last;

      expect(patchBodies()).toEqual([{ theme_logo: "a" }, { theme_logo: "c" }, { theme_logo: "e" }]);
    });

    it("keeps sending queued writes after one fails", async () => {
      setLoggedInUser(5, 3);
      fetchMock()
        .mockRejectedValueOnce(new TypeError("offline"))
        .mockResolvedValue(serverSettings({}, 4));
      const { SettingsSync } = await loadPage();

      SettingsSync.notifyLocalChange("Theme", "Main", "pony", "hexagon");
      await SettingsSync.notifyLocalChange("Theme", "Extra", "stars", "hexagon");

      expect(patchBodies()).toEqual([{ theme_main: "pony" }, { theme_extra: "stars" }]);
    });
  });

  describe("failed writes", () => {
    it("rolls back a failed first-time save and leaves the cache dirty", async () => {
      setSyncMetadata(5, 3);
      setLoggedInUser(5, 3);
      fetchMock().mockResolvedValue(jsonResponse({}, { status: 422 }));
      const { SettingsSync, LStorage, Toast } = await loadPage();

      LStorage.Posts.VideoPlayer = "native";
      await SettingsSync.notifyLocalChange("Posts", "VideoPlayer", "native", "custom");

      expect(LStorage.Posts.VideoPlayer).toBe("custom");
      expect(isDirty()).toBe(true);
      expect(Toast.alert).toHaveBeenCalledWith(FAILURE_TOAST);
    });

    it("rolls a failed coalesced write back to the last value the server confirmed", async () => {
      setLoggedInUser(5, 3);
      const first = deferred<unknown>();
      fetchMock()
        .mockImplementationOnce(() => first.promise)
        .mockRejectedValueOnce(new TypeError("offline"));
      const { SettingsSync, LStorage, Toast } = await loadPage();

      LStorage.Theme.Main = "pony";
      SettingsSync.notifyLocalChange("Theme", "Main", "pony", "hexagon");
      await tick();
      LStorage.Theme.Main = "serpent";
      SettingsSync.notifyLocalChange("Theme", "Main", "serpent", "pony");
      LStorage.Theme.Main = "bloodlust";
      const last = SettingsSync.notifyLocalChange("Theme", "Main", "bloodlust", "serpent");
      first.resolve(serverSettings({}, 4));
      await last;

      expect(patchBodies()).toEqual([{ theme_main: "pony" }, { theme_main: "bloodlust" }]);
      expect(LStorage.Theme.Main).toBe("pony");
      expect(Toast.alert).toHaveBeenCalledExactlyOnceWith(FAILURE_TOAST);
    });

    it("rolls back to the value before the burst when no write in it succeeded", async () => {
      setLoggedInUser(5, 3);
      const first = deferred<unknown>();
      fetchMock()
        .mockImplementationOnce(() => first.promise)
        .mockRejectedValueOnce(new TypeError("offline"));
      const { SettingsSync, LStorage, Toast } = await loadPage();

      LStorage.Theme.Main = "pony";
      SettingsSync.notifyLocalChange("Theme", "Main", "pony", "hexagon");
      await tick();
      LStorage.Theme.Main = "serpent";
      SettingsSync.notifyLocalChange("Theme", "Main", "serpent", "pony");
      LStorage.Theme.Main = "bloodlust";
      const last = SettingsSync.notifyLocalChange("Theme", "Main", "bloodlust", "serpent");
      first.resolve(jsonResponse({}, { status: 500 }));
      await last;

      expect(LStorage.Theme.Main).toBe("hexagon");
      expect(Toast.alert).toHaveBeenCalledOnce(); // The superseded failure stays quiet
    });

    it("does not let a superseded failure revert a later change back to the same value (ABA)", async () => {
      setLoggedInUser(5, 3);
      const first = deferred<unknown>();
      fetchMock()
        .mockImplementationOnce(() => first.promise)
        .mockResolvedValue(serverSettings({}, 4));
      const { SettingsSync, LStorage, Toast } = await loadPage();

      LStorage.Theme.Main = "pony";
      SettingsSync.notifyLocalChange("Theme", "Main", "pony", "hexagon");
      await tick();
      LStorage.Theme.Main = "serpent";
      SettingsSync.notifyLocalChange("Theme", "Main", "serpent", "pony");
      LStorage.Theme.Main = "pony";
      const last = SettingsSync.notifyLocalChange("Theme", "Main", "pony", "serpent");
      first.resolve(jsonResponse({}, { status: 500 }));
      await last;

      expect(patchBodies()).toEqual([{ theme_main: "pony" }, { theme_main: "pony" }]);
      expect(LStorage.Theme.Main).toBe("pony");
      expect(Toast.alert).not.toHaveBeenCalled();
    });

    it("does not roll back a value another tab has since changed", async () => {
      setLoggedInUser(5, 3);
      const response = deferred<unknown>();
      fetchMock().mockImplementation(() => response.promise);
      const { SettingsSync, LStorage } = await loadPage();

      LStorage.Theme.Main = "pony";
      const write = SettingsSync.notifyLocalChange("Theme", "Main", "pony", "hexagon");
      localStorage.setItem("theme", "serpent"); // Another tab
      response.resolve(jsonResponse({}, { status: 500 }));
      await write;

      expect(LStorage.Theme.Main).toBe("serpent");
      expect(isDirty()).toBe(true);
    });

    it.each([401, 403, 409])("keeps the optimistic value and marks the cache dirty on %s", async (status) => {
      setSyncMetadata(5, 3);
      setLoggedInUser(5, 3);
      fetchMock().mockResolvedValue(jsonResponse({}, { status }));
      const { SettingsSync, LStorage, Toast } = await loadPage();

      LStorage.Posts.VideoPlayer = "native";
      await SettingsSync.notifyLocalChange("Posts", "VideoPlayer", "native", "custom");

      expect(LStorage.Posts.VideoPlayer).toBe("native");
      expect(isDirty()).toBe(true);
      expect(Toast.alert).toHaveBeenCalledWith(SESSION_TOAST);
    });

    it("ignores a superseded stale-session failure", async () => {
      setLoggedInUser(5, 3);
      const first = deferred<unknown>();
      fetchMock()
        .mockImplementationOnce(() => first.promise)
        .mockResolvedValue(serverSettings({}, 4));
      const { SettingsSync, LStorage, Toast } = await loadPage();

      LStorage.Theme.Main = "pony";
      SettingsSync.notifyLocalChange("Theme", "Main", "pony", "hexagon");
      await tick();
      LStorage.Theme.Main = "serpent";
      const last = SettingsSync.notifyLocalChange("Theme", "Main", "serpent", "pony");
      first.resolve(jsonResponse({}, { status: 409 }));
      await last;

      expect(LStorage.Theme.Main).toBe("serpent");
      expect(Toast.alert).not.toHaveBeenCalled();
    });
  });

  describe("reconciliation", () => {
    it("discards a GET when this tab changes a setting while it is in flight", async () => {
      setSyncMetadata(5, 3);
      setLoggedInUser(5, 4);
      const response = deferred<unknown>();
      fetchMock()
        .mockImplementationOnce(() => response.promise)
        .mockResolvedValue(serverSettings({}, 5));
      const { SettingsSync, LStorage } = await loadPage();

      const syncing = SettingsSync.sync();
      LStorage.Theme.Main = "pony";
      await SettingsSync.notifyLocalChange("Theme", "Main", "pony", "hexagon");
      response.resolve(serverSettings({ theme_main: "serpent" }, 4));
      await syncing;

      expect(LStorage.Theme.Main).toBe("pony");
      expect(localStorage.getItem("e6.sync.rev")).toBe("3");
      expect(isDirty()).toBe(true);
    });

    it("discards a GET when another tab dirties the cache while it is in flight", async () => {
      setSyncMetadata(5, 3);
      setLoggedInUser(5, 4);
      const response = deferred<unknown>();
      fetchMock().mockImplementation(() => response.promise);
      const { SettingsSync, LStorage } = await loadPage();

      const syncing = SettingsSync.sync();
      localStorage.setItem("e6.sync.dtoken", "other-tab");
      response.resolve(serverSettings({ theme_main: "serpent" }, 4));
      await syncing;

      expect(LStorage.Theme.Main).toBe("hexagon");
      expect(localStorage.getItem("e6.sync.rev")).toBe("3");
      expect(isDirty()).toBe(true);
    });

    it("stays dirty when another tab changes a setting mid-reconciliation", async () => {
      setSyncMetadata(5, 3);
      setLoggedInUser(5, 4);
      fetchMock().mockResolvedValue(serverSettings({}, 4));
      const { SettingsSync } = await loadPage();

      const setItem = localStorage.setItem.bind(localStorage);
      vi.spyOn(localStorage, "setItem").mockImplementation((key: string, value: string) => {
        setItem(key, value);
        // Lands after the token check, before ReconciledToken is restored
        if (key === "e6.sync.uid" && value === "5") setItem("e6.sync.dtoken", "other-tab");
      });
      await SettingsSync.sync();

      expect(localStorage.getItem("e6.sync.rev")).toBe("4");
      expect(isDirty()).toBe(true);
    });

    it("rejects a GET older than the revision already recorded for the same account", async () => {
      setSyncMetadata(5, 7, { dirty: true });
      setLoggedInUser(5, 7);
      fetchMock().mockResolvedValue(serverSettings({ theme_main: "pony" }, 6));
      const { SettingsSync, LStorage } = await loadPage();

      await SettingsSync.sync();

      expect(LStorage.Theme.Main).toBe("hexagon");
      expect(localStorage.getItem("e6.sync.rev")).toBe("7");
    });

    it("does not compare revisions across accounts", async () => {
      setSyncMetadata(5, 7);
      setLoggedInUser(9, 2);
      fetchMock().mockResolvedValue(serverSettings({ theme_main: "pony" }, 2));
      stubReload();
      const { SettingsSync, LStorage } = await loadPage();

      await SettingsSync.sync();

      expect(LStorage.Theme.Main).toBe("pony");
      expect(localStorage.getItem("e6.sync.uid")).toBe("9");
      expect(localStorage.getItem("e6.sync.rev")).toBe("2");
    });

    it("serializes concurrent GETs from two tabs, so an older one cannot land after a newer one", async () => {
      stubReload();
      setSyncMetadata(5, 4);
      setLoggedInUser(5, 6);
      fetchMock()
        .mockResolvedValueOnce(serverSettings({ theme_main: "serpent" }, 6)) // tab B
        .mockResolvedValueOnce(serverSettings({ theme_main: "pony" }, 5)); // tab A, older

      // Hold the lock so both tabs queue on it with their responses already in hand
      const gate = deferred<void>();
      const holding = navigator.locks.request("e6.settings-sync", () => gate.promise);
      const tabB = await loadPage();
      const syncB = tabB.SettingsSync.sync();
      await tick();
      const tabA = await loadPage();
      const syncA = tabA.SettingsSync.sync();
      await tick();

      gate.resolve();
      await Promise.all([holding, syncA, syncB]);

      expect(tabA.LStorage.Theme.Main).toBe("serpent");
      expect(localStorage.getItem("e6.sync.rev")).toBe("6");
      expect(isDirty()).toBe(false);
    });

    it("never holds the lock during the request, and writes only while holding it", async () => {
      const { lock } = installLocks();
      stubReload();
      setSyncMetadata(5, 3);
      setLoggedInUser(5, 4);
      const pending = deferred<unknown>();
      fetchMock()
        .mockImplementationOnce(() => pending.promise) // tab A, still in flight
        .mockResolvedValue(serverSettings({ theme_main: "pony" }, 4)); // tab B

      const tabA = await loadPage();
      const syncA = tabA.SettingsSync.sync();
      await tick();

      const tabB = await loadPage();
      const writes: string[] = [];
      const setItem = localStorage.setItem.bind(localStorage);
      vi.spyOn(localStorage, "setItem").mockImplementation((key: string, value: string) => {
        if (!lock.held) writes.push(key);
        setItem(key, value);
      });
      await tabB.SettingsSync.sync(); // Completes although tab A's request is outstanding

      expect(localStorage.getItem("e6.sync.rev")).toBe("4");
      expect(tabB.LStorage.Theme.Main).toBe("pony");
      expect(writes).toEqual([]); // Nothing written outside the lock

      pending.resolve(serverSettings({}, 4));
      await syncA;
    });

    it("writes the reconciliation steps in order: invalidate, apply, then record", async () => {
      stubReload();
      setSyncMetadata(5, 3);
      setLoggedInUser(5, 4);
      fetchMock().mockResolvedValue(serverSettings({ theme_main: "pony" }, 4));
      const { SettingsSync } = await loadPage();

      const writes: string[] = [];
      const setItem = localStorage.setItem.bind(localStorage);
      vi.spyOn(localStorage, "setItem").mockImplementation((key: string, value: string) => {
        writes.push(key === "e6.sync.rtoken" ? `${key}=${value === "t0" ? "t0" : "fresh"}` : `${key}=${value}`);
        setItem(key, value);
      });
      await SettingsSync.sync();

      expect(writes).toEqual([
        "e6.sync.rtoken=fresh",
        "e6.sync.uid=-1",
        "theme=pony",
        "e6.sync.rev=4",
        "e6.sync.uid=5",
        "e6.sync.rtoken=t0",
      ]);
    });

    it.each([
      ["the second applied setting", "e6.posts.video_player"],
      ["the revision", "e6.sync.rev"],
    ])("leaves the cache dirty when writing %s fails, and recovers on the next load", async (_label, failingKey) => {
      const reload = stubReload();
      setSyncMetadata(5, 3);
      setLoggedInUser(5, 4);
      fetchMock().mockResolvedValue(serverSettings({ theme_main: "pony", posts_video_player: "native" }, 4));

      const setItem = localStorage.setItem.bind(localStorage);
      const spy = vi.spyOn(localStorage, "setItem").mockImplementation((key: string, value: string) => {
        if (key === failingKey) throw new DOMException("full", "QuotaExceededError");
        setItem(key, value);
      });
      const first = await loadPage();
      await first.SettingsSync.sync();

      expect(reload).not.toHaveBeenCalled();
      expect(isDirty()).toBe(true);

      spy.mockRestore();
      const next = await loadPage();
      await next.SettingsSync.sync();

      expect(fetch).toHaveBeenCalledTimes(2);
      expect(isDirty()).toBe(false);
      expect(next.LStorage.Posts.VideoPlayer).toBe("native");
    });

    it("does not pair one account's revision with another's id when an account switch is interrupted", async () => {
      stubReload();
      setSyncMetadata(5, 3);
      setLoggedInUser(9, 50);
      fetchMock()
        .mockResolvedValueOnce(serverSettings({ theme_main: "pony" }, 50))
        .mockResolvedValueOnce(serverSettings({ theme_main: "serpent" }, 3));

      const setItem = localStorage.setItem.bind(localStorage);
      const spy = vi.spyOn(localStorage, "setItem").mockImplementation((key: string, value: string) => {
        if (key === "e6.sync.uid" && value === "9") throw new DOMException("full", "QuotaExceededError");
        setItem(key, value);
      });
      const accountB = await loadPage();
      await accountB.SettingsSync.sync();

      expect(localStorage.getItem("e6.sync.uid")).toBe("-1");
      expect(localStorage.getItem("e6.sync.rev")).toBe("50");
      expect(isDirty()).toBe(true);

      spy.mockRestore();
      setLoggedInUser(5, 3);
      const accountA = await loadPage();
      await accountA.SettingsSync.sync();

      expect(accountA.LStorage.Theme.Main).toBe("serpent");
      expect(localStorage.getItem("e6.sync.uid")).toBe("5");
      expect(localStorage.getItem("e6.sync.rev")).toBe("3");
      expect(isDirty()).toBe(false);
    });

    it("records nothing when the lock can't be acquired", async () => {
      const reload = stubReload();
      setSyncMetadata(5, 3, { dirty: true });
      setLoggedInUser(5, 4);
      fetchMock().mockResolvedValue(serverSettings({ theme_main: "pony" }, 4));
      Object.defineProperty(navigator, "locks", {
        value: { request: vi.fn().mockRejectedValue(new DOMException("denied", "SecurityError")) },
        configurable: true,
      });
      const { SettingsSync, LStorage } = await loadPage();

      await expect(SettingsSync.sync()).resolves.toBeUndefined();

      expect(LStorage.Theme.Main).toBe("hexagon");
      expect(localStorage.getItem("e6.sync.rev")).toBe("3");
      expect(localStorage.getItem("e6.sync.rtoken")).toBe("older");
      expect(reload).not.toHaveBeenCalled();
    });
  });

  describe("without Web Locks", () => {
    it.each([
      ["missing", undefined],
      ["without a request function", {}],
    ])("turns syncing off in both directions when navigator.locks is %s", async (_label, locks) => {
      removeLocks();
      if (locks) Object.defineProperty(navigator, "locks", { value: locks, configurable: true });
      const reload = stubReload();
      setSyncMetadata(5, 3);
      setLoggedInUser(5, 4);
      const { SettingsSync, LStorage } = await loadPage();

      await SettingsSync.sync();
      LStorage.Theme.Main = "pony";
      await SettingsSync.notifyLocalChange("Theme", "Main", "pony", "hexagon");

      expect(fetch).not.toHaveBeenCalled();
      expect(reload).not.toHaveBeenCalled();
      expect(LStorage.Theme.Main).toBe("pony");
      expect(isDirty()).toBe(true); // Local changes still rotate DirtyToken
    });

    it("resumes with a full GET once Web Locks are available", async () => {
      removeLocks();
      setSyncMetadata(5, 3);
      setLoggedInUser(5, 3);
      const withoutLocks = await loadPage();
      withoutLocks.LStorage.Theme.Main = "pony";
      await withoutLocks.SettingsSync.notifyLocalChange("Theme", "Main", "pony", "hexagon");
      expect(fetch).not.toHaveBeenCalled();

      installLocks();
      fetchMock().mockResolvedValue(serverSettings({}, 3));
      const withLocks = await loadPage();
      await withLocks.SettingsSync.sync();

      expect(getCalls()).toHaveLength(1);
      expect(isDirty()).toBe(false);
    });
  });

  describe("guests", () => {
    it("marks a guest change dirty without contacting the server, so the next logged-in load fetches", async () => {
      setSyncMetadata(5, 3);
      setSiteData("site-user", { is: { anonymous: true } });
      const guest = await loadPage();
      await guest.SettingsSync.notifyLocalChange("Theme", "Main", "pony", "hexagon");

      expect(fetch).not.toHaveBeenCalled();
      expect(isDirty()).toBe(true);

      setLoggedInUser(5, 3);
      fetchMock().mockResolvedValue(serverSettings({}, 3));
      const member = await loadPage();
      await member.SettingsSync.sync();

      expect(getCalls()).toHaveLength(1);
    });
  });

  describe("reload safety", () => {
    it("waits for every queued write, including ones queued while waiting, before reloading", async () => {
      const reload = stubReload();
      setSyncMetadata(5, 3);
      setLoggedInUser(5, 4);
      const firstWrite = deferred<unknown>();
      const secondWrite = deferred<unknown>();
      const writes = [firstWrite.promise, secondWrite.promise];
      fetchMock().mockImplementation((_url: string, init?: RequestInit) => (init?.method === "PATCH"
        ? writes.shift()
        : Promise.resolve(serverSettings({ theme_main: "pony" }, 4))));
      const { SettingsSync } = await loadPage();

      SettingsSync.notifyLocalChange("Posts", "VideoPlayer", "native", "custom");
      const syncing = SettingsSync.sync();
      await tick();
      SettingsSync.notifyLocalChange("Theme", "Extra", "stars", "hexagon"); // Queued while waiting

      firstWrite.resolve(serverSettings({}, 5));
      await tick();
      expect(reload).not.toHaveBeenCalled();

      secondWrite.resolve(serverSettings({}, 6));
      await syncing;
      expect(reload).toHaveBeenCalledOnce();
    });
  });

  describe("storage unavailable", () => {
    it("neither fetches, reloads nor sends anything", async () => {
      const reload = stubReload();
      setLoggedInUser(5, 4);
      fetchMock().mockResolvedValue(serverSettings({ theme_main: "pony" }, 4));
      const { SettingsSync, LStorage } = await loadPage();
      LStorage.provider._isAvailable = false;

      await SettingsSync.sync();
      await SettingsSync.notifyLocalChange("Theme", "Main", "pony", "hexagon");

      expect(fetch).not.toHaveBeenCalled();
      expect(reload).not.toHaveBeenCalled();
    });
  });
});
