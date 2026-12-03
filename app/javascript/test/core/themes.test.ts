import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { jsonResponse, setSiteData } from "../helpers";

async function load () {
  return (await import("@/core/themes")).default as Record<string, unknown>;
}

describe("Theme setters", () => {
  beforeEach(() => {
    for (const attr of [...document.body.getAttributeNames()])
      document.body.removeAttribute(attr);
    document.body.className = "";
  });

  it("writes the manifest attribute name for the navbar", async () => {
    const Theme = await load();
    Theme.Navbar = "bottom";

    expect(document.body.dataset.thNav).toBe("bottom");
    expect(document.body.hasAttribute("data-th-navbar")).toBe(false);
    expect(localStorage.getItem("theme-nav")).toBe("bottom");
  });

  it("does not mirror settings outside the manifest onto the body", async () => {
    const Theme = await load();
    Theme.Gestures = true;
    Theme.WikiExcerpt = 2;

    expect(document.body.getAttributeNames().filter((name) => name.startsWith("data-"))).toEqual([]);
  });

  it("reads values from the right storage group", async () => {
    const Theme = await load();
    Theme.WikiExcerpt = 2;
    expect(Theme.WikiExcerpt).toBe(2);
  });

  it("leaves main/extra unset on the static homepage", async () => {
    document.body.className = "c-static a-home";
    const Theme = await load();
    Theme.Main = "pony";
    Theme.Extra = "stars";
    Theme.Palette = "deut";

    expect(document.body.hasAttribute("data-th-main")).toBe(false);
    expect(document.body.hasAttribute("data-th-extra")).toBe(false);
    expect(document.body.dataset.thPalette).toBe("deut");
    expect(localStorage.getItem("theme")).toBe("pony");
  });
});

describe("Theme setters and settings sync", () => {
  beforeEach(() => {
    vi.stubGlobal("fetch", vi.fn().mockResolvedValue(jsonResponse({ settings: {}, settings_revision: 1 })));
    Object.defineProperty(navigator, "locks", { value: { request: vi.fn() }, configurable: true });
    setSiteData("site-user", { id: 5, settings_revision: 0 });
  });

  afterEach(() => {
    delete (navigator as unknown as Record<string, unknown>).locks;
  });

  it("passes every synced setting to SettingsSync with the same type the storage getter returns", async () => {
    const SettingsSync = (await import("@/core/SettingsSync")).default;
    const notify = vi.spyOn(SettingsSync, "notifyLocalChange").mockResolvedValue();
    const LStorage = (await import("@/utility/storage/Local")).default;
    const Theme = await load();

    for (const [label, settings] of Object.entries(Theme.Values as Record<string, string[]>)) {
      for (const one of settings) {
        const previous = LStorage[label][one];
        // The raw strings a <select> hands over
        const raw = typeof previous === "boolean" ? String(!previous) : typeof previous === "number" ? "2" : "picked";

        Theme[one] = raw;

        expect(notify).toHaveBeenLastCalledWith(label, one, LStorage[label][one], previous);
        expect(typeof LStorage[label][one]).toBe(typeof previous);
      }
    }
  });

  it("sends the value the user picked even if another tab overwrites storage right after the write", async () => {
    const Theme = await load();
    const setItem = localStorage.setItem.bind(localStorage);
    vi.spyOn(localStorage, "setItem").mockImplementation((key: string, value: string) => {
      setItem(key, value);
      if (key === "e6.posts.wiki") setItem(key, "0"); // Another tab's reconciliation lands here
    });

    Theme.WikiExcerpt = "2";
    await vi.waitFor(() => expect(fetch).toHaveBeenCalled());

    const [, init] = (fetch as unknown as ReturnType<typeof vi.fn>).mock.calls[0];
    expect(JSON.parse(init.body)).toEqual({ settings: { posts_wiki_excerpt: 2 } });
  });
});
