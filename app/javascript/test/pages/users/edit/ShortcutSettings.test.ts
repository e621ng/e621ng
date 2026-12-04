import { afterEach, describe, expect, it, vi } from "vitest";
import { setSiteData } from "../../../helpers";

function render ({ find = "", is = {} }: { find?: string, is?: Record<string, boolean> } = {}): void {
  document.body.innerHTML = `
    <nav class="settings-nav">
      <input type="search" name="find" value="${find}">
      <ul class="settings-nav-list"><li><a href="?tab=shortcuts" data-section="shortcuts">Shortcuts</a></li></ul>
    </nav>
    <form class="settings-content">
      <section class="settings-section" id="settings-shortcuts" data-section="shortcuts">
        <p class="device-storage-unavailable" hidden>Cannot save</p>
        <settings-group name="enable">Shortcuts</settings-group>
        <settings-entry group="enable" search="keyboard shortcuts enable">Enable</settings-entry>
        <div data-shortcut-settings></div>
        <template id="shortcut-reset-icon"><svg class="reset-icon"></svg></template>
      </section>
      <p class="settings-no-results" hidden>No settings found.</p>
    </form>`;
  setSiteData("site-user", { is: { anonymous: true, ...is } });
}

async function load () {
  return (await import("@/pages/users/edit/ShortcutSettings")).default.instance;
}

const keys = (action: string) => document.querySelector<HTMLElement>(`.hotkey-keys[data-action="${action}"]`);
const rebind = (action: string, index = 0) => document.querySelector<HTMLButtonElement>(`button.hotkey-rebind[data-action="${action}"][data-index="${index}"]`);
const resetButton = (action: string) => document.querySelector<HTMLButtonElement>(`button.hotkey-reset[data-action="${action}"]`);
const entry = (name: string) => Array.from(document.querySelectorAll<HTMLElement>("settings-entry.shortcut-entry"))
  .find((one) => one.querySelector("settings-head").textContent === name);

function press (...held: string[]): void {
  $(document).trigger("e6.hotkeys.keydown", [new Set(held)]);
}
function releaseAll (): void {
  $(document).trigger("e6.hotkeys.keyup", [new Set()]);
}

describe("ShortcutSettings", () => {
  afterEach(() => {
    $(document).off("e6.hotkeys.keyup.bind e6.hotkeys.keydown.bind");
    window.history.replaceState({}, "", "/users/settings");
  });

  it("builds a searchable entry per action, grouped by category", async () => {
    render();
    await load();

    const upvote = entry("Vote Up");
    expect(upvote.getAttribute("group")).toBe("shortcuts-posts");
    expect(upvote.getAttribute("search")).toContain("upvote");
    expect(upvote.getAttribute("search")).toContain("keyboard shortcut");
    expect(document.querySelector("settings-group[name='shortcuts-reverse-image-search']").textContent).toBe("Reverse Image Search");

    expect(rebind("upvote", 0).textContent).toBe("Z");
    expect(rebind("upvote", 1).textContent).toBe("");
    expect(keys("upvote").dataset.default).toBe("true");
    expect(resetButton("upvote").querySelector("svg.reset-icon")).not.toBeNull();
  });

  it("never renders submit buttons, since the section sits inside the settings form", async () => {
    render();
    await load();

    const buttons = Array.from(document.querySelectorAll<HTMLButtonElement>("[data-shortcut-settings] button"));
    expect(buttons.length).toBeGreaterThan(0);
    expect(buttons.every((button) => button.type === "button")).toBe(true);
  });

  it("only lists tag scripts and approvals for the matching levels", async () => {
    render();
    await load();
    expect(entry("Script 1")).toBeUndefined();
    expect(entry("Approve")).toBeUndefined();
  });

  it("lists tag scripts and approvals for janitors", async () => {
    render({ is: { anonymous: false, privileged: true, janitor: true } });
    await load();
    expect(entry("Script 1")).toBeDefined();
    expect(entry("Approve")).toBeDefined();
  });

  it("rebinds a key once every key is released", async () => {
    render();
    await load();

    rebind("upvote", 1).click();
    expect(rebind("upvote", 1).textContent).toBe("...");
    expect(rebind("upvote", 1).dataset.ready).toBe("true");

    press("Shift", "U");
    expect(rebind("upvote", 1).textContent).toBe("Shift+U");
    releaseAll();

    expect(rebind("upvote", 1).dataset.ready).toBeUndefined();
    expect(localStorage.getItem("e6.htk.upvote")).toBe("Z|Shift+U");
    expect(keys("upvote").dataset.default).toBe("false");
    expect(entry("Vote Up").getAttribute("data-status")).toBe("Saved");
  });

  it("clears the binding when aborted with Escape", async () => {
    render();
    await load();

    rebind("upvote", 0).click();
    press("Escape");

    expect(rebind("upvote", 0).textContent).toBe("");
    expect(localStorage.getItem("e6.htk.upvote")).toBe("");
    expect(keys("upvote").dataset.default).toBe("false");
  });

  it("restores the previous value when another rebind starts", async () => {
    render();
    await load();

    rebind("upvote", 0).click();
    rebind("downvote", 0).click();

    expect(rebind("upvote", 0).textContent).toBe("Z");
    expect(rebind("downvote", 0).textContent).toBe("...");
  });

  it("abandons a pending rebind when focus moves into a text field", async () => {
    render();
    await load();

    rebind("upvote", 0).click();
    document.querySelector<HTMLInputElement>("input[name=find]").focus();
    expect(rebind("upvote", 0).textContent).toBe("Z");
    expect(rebind("upvote", 0).dataset.ready).toBeUndefined();

    press("H");
    releaseAll();
    expect(rebind("upvote", 0).textContent).toBe("Z");
    expect(localStorage.getItem("e6.htk.upvote")).toBeNull();
  });

  it("ignores keys typed into a text field while a rebind is pending", async () => {
    render();
    await load();

    // Focused without a focusin reaching the page, e.g. by a script
    const input = document.querySelector<HTMLInputElement>("input[name=find]");
    rebind("upvote", 0).click();
    vi.spyOn(document, "activeElement", "get").mockReturnValue(input);

    press("H");
    releaseAll();
    expect(rebind("upvote", 0).textContent).toBe("...");
    expect(localStorage.getItem("e6.htk.upvote")).toBeNull();
  });

  it("stops listening when the action is reset during a pending rebind", async () => {
    render();
    await load();

    rebind("upvote", 0).click();
    resetButton("upvote").click();
    expect(rebind("upvote", 0).textContent).toBe("Z");

    press("H");
    releaseAll();
    expect(rebind("upvote", 0).textContent).toBe("Z");
    expect(localStorage.getItem("e6.htk.upvote")).toBeNull();
    expect(keys("upvote").dataset.default).toBe("true");
  });

  it("keeps waiting when the window loses focus before a key is pressed", async () => {
    render();
    await load();

    rebind("upvote", 0).click();
    releaseAll(); // Hotkeys fires this on window blur
    expect(rebind("upvote", 0).textContent).toBe("...");
    expect(localStorage.getItem("e6.htk.upvote")).toBeNull();

    press("H");
    releaseAll();
    expect(localStorage.getItem("e6.htk.upvote")).toBe("H");
  });

  it("resets a binding to its default", async () => {
    localStorage.setItem("e6.htk.upvote", "Shift+U");
    render();
    await load();
    expect(keys("upvote").dataset.default).toBe("false");

    resetButton("upvote").click();
    expect(rebind("upvote", 0).textContent).toBe("Z");
    expect(rebind("upvote", 1).textContent).toBe("");
    expect(localStorage.getItem("e6.htk.upvote")).toBeNull(); // Default values are removed
    expect(keys("upvote").dataset.default).toBe("true");
  });

  it("shows bindings read-only when storage is unavailable", async () => {
    const Provider = (await import("@/utility/storage/providers/LocalStorage")).default;
    vi.spyOn(Provider.prototype, "isAvailable", "get").mockReturnValue(false);
    vi.spyOn(console, "warn").mockImplementation(() => {});
    render();
    await load();

    expect(rebind("upvote", 0).disabled).toBe(true);
    expect(document.querySelector<HTMLElement>(".device-storage-unavailable").hidden).toBe(false);
  });

  it("builds its entries before SettingsNav applies a search", async () => {
    window.history.replaceState({}, "", "/users/settings?find=upvote");
    render({ find: "upvote" });
    await load();
    await import("@/pages/users/edit/SettingsNav").then((module) => module.default.instance);

    const visible = Array.from(document.querySelectorAll<HTMLElement>("settings-entry.shortcut-entry"))
      .filter((one) => !one.hidden)
      .map((one) => one.querySelector("settings-head").textContent);
    expect(visible).toEqual(["Vote Up"]);
    expect(document.querySelector<HTMLElement>("settings-group[name='shortcuts-posts']").hidden).toBe(false);
    expect(document.querySelector<HTMLElement>("settings-group[name='shortcuts-general']").hidden).toBe(true);
  });

  it("does nothing on pages without the shortcut list", async () => {
    document.body.innerHTML = "<p>Nothing here</p>";
    setSiteData("site-user", { is: { anonymous: true } });
    await expect(load()).resolves.toBeDefined();
  });
});
