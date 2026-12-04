import { describe, expect, it, vi } from "vitest";

function render (): void {
  document.body.innerHTML = `
    <section class="settings-section" data-section="appearance">
      <p class="device-storage-unavailable" hidden>Cannot save</p>
      <settings-entry search="font accessibility device">
        <select id="font" data-local-setting="Theme.Font" disabled>
          <option value="Verdana">Verdana</option>
          <option value="Lexend">Lexend</option>
        </select>
      </settings-entry>
      <settings-entry search="sticky header device">
        <input type="checkbox" id="sticky" data-local-setting="Theme.StickyHeader" disabled>
      </settings-entry>
      <settings-entry search="wiki excerpt device">
        <select id="excerpt" data-local-setting="Posts.WikiExcerpt" disabled>
          <option value="0">Collapsed</option><option value="1">Expanded</option><option value="2">Disabled</option>
        </select>
      </settings-entry>
      <settings-entry search="bogus">
        <select id="bogus" data-local-setting="Theme.Bogus" disabled><option value="a">A</option></select>
      </settings-entry>
      <settings-entry search="mascot">
        <button type="button" data-device-reset="mascot" disabled>Randomize</button>
        <settings-hint data-device-reset-value="mascot">Random</settings-hint>
      </settings-entry>
    </section>`;
}

async function load () {
  return (await import("@/pages/users/edit/DeviceSettings")).default.instance;
}

const control = <T extends HTMLElement>(id: string) => document.getElementById(id) as T;

function change (element: HTMLInputElement | HTMLSelectElement, value?: string): void {
  if (element instanceof HTMLInputElement) element.checked = !element.checked;
  else element.value = value;
  element.dispatchEvent(new Event("change"));
}

describe("DeviceSettings", () => {
  it("loads stored values and enables the controls", async () => {
    localStorage.setItem("theme-font", "Lexend");
    localStorage.setItem("theme-sheader", "true");
    localStorage.setItem("e6.posts.wiki", "2");
    render();
    await load();

    expect(control<HTMLSelectElement>("font").value).toBe("Lexend");
    expect(control<HTMLSelectElement>("font").disabled).toBe(false);
    expect(control<HTMLInputElement>("sticky").checked).toBe(true);
    expect(control<HTMLSelectElement>("excerpt").disabled).toBe(false);
  });

  it("saves select changes and applies them to the page", async () => {
    render();
    await load();

    change(control<HTMLSelectElement>("font"), "Lexend");
    expect(localStorage.getItem("theme-font")).toBe("Lexend");
    expect(document.body.dataset.thFont).toBe("Lexend");
    expect(control("font").closest("settings-entry").getAttribute("data-status")).toBe("Saved");
  });

  it("saves toggles as booleans", async () => {
    render();
    await load();

    change(control<HTMLInputElement>("sticky"));
    expect(localStorage.getItem("theme-sheader")).toBe("true");
    expect(document.body.dataset.thStickyheader).toBe("true");

    change(control<HTMLInputElement>("sticky"));
    expect(localStorage.getItem("theme-sheader")).toBeNull(); // Default values are removed
  });

  it("stores numeric selects as numbers", async () => {
    render();
    await load();

    change(control<HTMLSelectElement>("excerpt"), "2");
    const LStorage = (await import("@/utility/storage/Local")).default;
    expect(LStorage.Posts.WikiExcerpt).toBe(2);
  });

  it("leaves unknown settings disabled", async () => {
    render();
    await load();

    expect(control<HTMLSelectElement>("bogus").disabled).toBe(true);
    expect(control<HTMLSelectElement>("font").disabled).toBe(false);
  });

  it("shows a warning and keeps controls disabled when storage is unavailable", async () => {
    // Replacing localStorage itself would break the global afterEach, so fake the availability check
    const Provider = (await import("@/utility/storage/providers/LocalStorage")).default;
    vi.spyOn(Provider.prototype, "isAvailable", "get").mockReturnValue(false);
    vi.spyOn(console, "warn").mockImplementation(() => {});
    render();
    await load();

    expect(document.querySelector<HTMLElement>(".device-storage-unavailable").hidden).toBe(false);
    expect(control<HTMLSelectElement>("font").disabled).toBe(true);
  });

  it("keeps the mascot reset disabled while the mascot is random", async () => {
    render();
    await load();

    expect(document.querySelector<HTMLButtonElement>("[data-device-reset='mascot']").disabled).toBe(true);
  });

  it("unpins a pinned mascot", async () => {
    document.cookie = "mascot=3; path=/";
    render();
    await load();

    const button = document.querySelector<HTMLButtonElement>("[data-device-reset='mascot']");
    const hint = document.querySelector<HTMLElement>("[data-device-reset-value='mascot']");
    expect(hint.textContent).toBe("Pinned to mascot #3.");

    button.click();
    expect(button.disabled).toBe(true);
    expect(document.cookie).not.toContain("mascot=3");
  });

  it("does nothing on pages without device settings", async () => {
    document.body.innerHTML = "<p>Nothing here</p>";
    await expect(load()).resolves.toBeDefined();
  });
});
