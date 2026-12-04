import { describe, expect, it, vi } from "vitest";
import { jsonResponse, tick } from "../../../helpers";

function render ({ form = true } = {}): void {
  const body = `
    <settings-entry autosave id="hide-comments">
      <settings-head>Hide comments</settings-head>
      <input name="user[hide_comments]" type="hidden" value="0">
      <input name="user[hide_comments]" type="checkbox" value="1" id="hide" checked>
    </settings-entry>
    <settings-entry autosave id="per-page">
      <settings-head>Per page</settings-head>
      <select name="user[per_page]" id="per"><option value="25">25</option><option value="75" selected>75</option></select>
    </settings-entry>
    <settings-entry id="blacklist">
      <settings-head>Blacklist</settings-head>
      <textarea name="user[blacklisted_tags]" id="blacklist-input">gore</textarea>
      <settings-save><button type="submit" data-settings-save id="blacklist-save">Save</button></settings-save>
    </settings-entry>
    <settings-entry id="avatar">
      <settings-head>Avatar</settings-head>
      <input type="text" name="user[avatar_id]" id="avatar-input" value="">
      <a class="st-button" id="avatar-crop" data-avatar-crop hidden>Crop</a>
      <settings-save><button type="submit" data-settings-save id="avatar-save">Save</button></settings-save>
    </settings-entry>
    <settings-entry id="device">
      <select data-local-setting="Theme.Main"><option value="hexagon">Hexagon</option></select>
    </settings-entry>
    <settings-submit><input type="submit" value="Save Settings" id="global-save"></settings-submit>`;

  document.body.innerHTML = form
    ? `<form class="settings-content" action="/users/1" method="post">
         <input type="hidden" name="_method" value="patch">
         <input type="hidden" name="authenticity_token" value="token">
         ${body}
       </form>`
    : `<div class="settings-content">${body}</div>`;
}

async function load () {
  return (await import("@/pages/users/edit/SettingsAutosave")).default.instance;
}

const $id = <T extends HTMLElement>(id: string) => document.getElementById(id) as T;
const form = () => document.querySelector<HTMLFormElement>("form.settings-content");

function mockFetch (...responses: any[]) {
  const fetch = vi.fn();
  for (const response of responses) fetch.mockResolvedValueOnce(response);
  fetch.mockResolvedValue(jsonResponse(null, { status: 204 }));
  vi.stubGlobal("fetch", fetch);
  return fetch;
}

function sentFields (fetch: ReturnType<typeof vi.fn>, call = 0): [string, string][] {
  return [...(fetch.mock.calls[call][1].body as FormData).entries()] as [string, string][];
}

function toggle (input: HTMLInputElement): void {
  input.checked = !input.checked;
  input.dispatchEvent(new Event("change", { bubbles: true }));
}

function type (input: HTMLInputElement | HTMLTextAreaElement, value: string): void {
  input.value = value;
  input.dispatchEvent(new Event("input", { bubbles: true }));
}

describe("SettingsAutosave", () => {
  it("marks the form ready, hiding the global Save button", async () => {
    render();
    await load();
    expect(form().dataset.autosave).toBe("ready");
  });

  it("does nothing for logged-out users, who have no form", async () => {
    const fetch = mockFetch();
    render({ form: false });
    await load();

    $id<HTMLSelectElement>("per").dispatchEvent(new Event("change", { bubbles: true }));
    expect(fetch).not.toHaveBeenCalled();
  });

  it("saves a toggle on change, sending only its entry", async () => {
    const fetch = mockFetch();
    render();
    await load();

    toggle($id("hide"));
    expect($id("hide-comments").getAttribute("data-status")).toBe("Saving…");
    expect($id("hide-comments").hasAttribute("data-status-busy")).toBe(true);
    await tick();

    expect(fetch).toHaveBeenCalledOnce();
    expect(fetch.mock.calls[0][0]).toBe("/users/1.json");
    expect(fetch.mock.calls[0][1].method).toBe("PATCH");
    expect(sentFields(fetch)).toEqual([["user[hide_comments]", "0"]]);
    expect($id("hide-comments").getAttribute("data-status")).toBe("Saved");
    expect($id("hide-comments").hasAttribute("data-status-busy")).toBe(false);
  });

  it("puts the control back and shows the error when saving fails", async () => {
    mockFetch(jsonResponse({ errors: { per_page: ["is not included in the list"] } }, { status: 422 }));
    render();
    await load();

    const select = $id<HTMLSelectElement>("per");
    select.value = "25";
    select.dispatchEvent(new Event("change", { bubbles: true }));
    await tick();

    expect(select.value).toBe("75");
    expect($id("per-page").getAttribute("data-status")).toBe("is not included in the list");
    expect($id("per-page").hasAttribute("data-status-error")).toBe(true);
    expect(form().dataset.autosave).toBe("ready");
  });

  it("reports network failures", async () => {
    const fetch = vi.fn().mockRejectedValue(new TypeError("Failed to fetch"));
    vi.stubGlobal("fetch", fetch);
    render();
    await load();

    toggle($id("hide"));
    await tick();
    expect($id<HTMLInputElement>("hide").checked).toBe(true);
    expect($id("hide-comments").hasAttribute("data-status-error")).toBe(true);
  });

  it("sends a change made during a save once the first request is done, with the latest value", async () => {
    let finish: (value: unknown) => void;
    const fetch = vi.fn()
      .mockReturnValueOnce(new Promise((resolve) => { finish = resolve; }))
      .mockResolvedValue(jsonResponse(null, { status: 204 }));
    vi.stubGlobal("fetch", fetch);
    render();
    await load();

    toggle($id("hide")); // off
    toggle($id("hide")); // on again, while the first request is running
    expect(fetch).toHaveBeenCalledOnce();

    finish(jsonResponse(null, { status: 204 }));
    await tick();
    await tick();

    expect(fetch).toHaveBeenCalledTimes(2);
    expect(sentFields(fetch, 1)).toEqual([["user[hide_comments]", "0"], ["user[hide_comments]", "1"]]);
  });

  it("skips the follow-up save when the latest value is the one just saved", async () => {
    let finish: (value: unknown) => void;
    const fetch = vi.fn()
      .mockReturnValueOnce(new Promise((resolve) => { finish = resolve; }))
      .mockResolvedValue(jsonResponse(null, { status: 204 }));
    vi.stubGlobal("fetch", fetch);
    render();
    await load();

    toggle($id("hide")); // off
    toggle($id("hide")); // on
    toggle($id("hide")); // off, as sent

    finish(jsonResponse(null, { status: 204 }));
    await tick();
    await tick();
    expect(fetch).toHaveBeenCalledOnce();
  });

  it("disables the Save button while saving, so repeated clicks send once", async () => {
    let finish: (value: unknown) => void;
    const fetch = vi.fn().mockReturnValueOnce(new Promise((resolve) => { finish = resolve; }));
    vi.stubGlobal("fetch", fetch);
    render();
    await load();

    const button = $id<HTMLButtonElement>("avatar-save");
    type($id("avatar-input"), "12345");
    button.click();
    expect(button.disabled).toBe(true);
    button.click();
    // Enter goes through the same queue
    $id("avatar-input").dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", bubbles: true }));

    finish(jsonResponse(null, { status: 204 }));
    await tick();
    await tick();
    expect(fetch).toHaveBeenCalledOnce();
    expect(button.disabled).toBe(true);
  });

  it("names the field in errors, unless the entry only has that field", async () => {
    mockFetch(jsonResponse({ errors: { "blacklisted_tags": ["is too long"], "dmail_filter.words": ["is too long"], "base": ["Try again"] } }, { status: 422 }));
    render();
    await load();

    type($id("blacklist-input"), "gore\nscat");
    $id<HTMLButtonElement>("blacklist-save").click();
    await tick();
    expect($id("blacklist").getAttribute("data-status")).toBe("is too long; Dmail filter words is too long; Try again");
  });

  it("shows the Crop button once an avatar is saved, and hides it once removed", async () => {
    mockFetch();
    render();
    await load();

    type($id("avatar-input"), "12345");
    $id<HTMLButtonElement>("avatar-save").click();
    await tick();
    expect($id("avatar-crop").hidden).toBe(false);
    expect($id("avatar").classList.contains("with-buttons")).toBe(true);

    type($id("avatar-input"), "");
    $id<HTMLButtonElement>("avatar-save").click();
    await tick();
    expect($id("avatar-crop").hidden).toBe(true);
    expect($id("avatar").classList.contains("with-buttons")).toBe(false);
  });

  it("enables an entry's Save button only when its text has changed", async () => {
    render();
    await load();

    const button = $id<HTMLButtonElement>("blacklist-save");
    expect(button.disabled).toBe(true);

    type($id("blacklist-input"), "gore\nscat");
    expect(button.disabled).toBe(false);

    type($id("blacklist-input"), "gore");
    expect(button.disabled).toBe(true);
  });

  it("saves only the entry when its Save button is clicked, without submitting the form", async () => {
    const fetch = mockFetch();
    render();
    await load();
    const submitted = vi.fn();
    form().addEventListener("submit", (event) => { if (!event.defaultPrevented) submitted(); });

    type($id("blacklist-input"), "gore\nscat");
    $id<HTMLButtonElement>("blacklist-save").click();
    await tick();

    expect(submitted).not.toHaveBeenCalled();
    expect(sentFields(fetch)).toEqual([["user[blacklisted_tags]", "gore\nscat"]]);
    expect($id<HTMLButtonElement>("blacklist-save").disabled).toBe(true);
  });

  it("keeps the text and the Save button when saving fails", async () => {
    mockFetch(jsonResponse({ errors: { blacklisted_tags: ["is too long"] } }, { status: 422 }));
    render();
    await load();

    type($id("blacklist-input"), "gore\nscat");
    $id<HTMLButtonElement>("blacklist-save").click();
    await tick();

    expect($id<HTMLTextAreaElement>("blacklist-input").value).toBe("gore\nscat");
    expect($id<HTMLButtonElement>("blacklist-save").disabled).toBe(false);
    expect($id("blacklist").getAttribute("data-status")).toBe("is too long");
  });

  it("clears an error once the user gets back to the entry", async () => {
    mockFetch(
      jsonResponse({ errors: { blacklisted_tags: ["is too long"] } }, { status: 422 }),
      jsonResponse({ errors: { per_page: ["is not included in the list"] } }, { status: 422 }),
    );
    render();
    await load();

    type($id("blacklist-input"), "gore\nscat");
    $id<HTMLButtonElement>("blacklist-save").click();
    await tick();
    expect($id("blacklist").hasAttribute("data-status-error")).toBe(true);

    // Other entries leave it alone
    $id("avatar-input").dispatchEvent(new FocusEvent("focusin", { bubbles: true }));
    expect($id("blacklist").hasAttribute("data-status-error")).toBe(true);

    type($id("blacklist-input"), "gore");
    expect($id("blacklist").hasAttribute("data-status")).toBe(false);

    const select = $id<HTMLSelectElement>("per");
    select.value = "25";
    select.dispatchEvent(new Event("change", { bubbles: true }));
    await tick();
    expect($id("per-page").hasAttribute("data-status-error")).toBe(true);

    select.dispatchEvent(new Event("pointerdown", { bubbles: true }));
    expect($id("per-page").hasAttribute("data-status")).toBe(false);
  });

  it("saves the entry on Enter in a text field, instead of submitting the form", async () => {
    const fetch = mockFetch();
    render();
    await load();

    type($id("avatar-input"), "12345");
    const event = new KeyboardEvent("keydown", { key: "Enter", bubbles: true, cancelable: true });
    $id("avatar-input").dispatchEvent(event);
    await tick();

    expect(event.defaultPrevented).toBe(true);
    expect(sentFields(fetch)).toEqual([["user[avatar_id]", "12345"]]);
  });

  it("leaves the global Save button free to submit the whole form", async () => {
    render();
    await load();

    const event = new SubmitEvent("submit", { cancelable: true, submitter: $id("global-save") });
    form().dispatchEvent(event);
    expect(event.defaultPrevented).toBe(false);
  });

  it("warns before leaving with unsaved text only", async () => {
    render();
    await load();

    const leave = () => {
      const event = new Event("beforeunload", { cancelable: true });
      window.dispatchEvent(event);
      return event.defaultPrevented;
    };
    expect(leave()).toBe(false);

    type($id("blacklist-input"), "gore\nscat");
    expect(leave()).toBe(true);
  });

  // Firefox restores typed form state on reload, before module scripts run
  describe("with form state restored by the browser", () => {
    it("treats restored text as unsaved", async () => {
      const fetch = mockFetch();
      render();
      $id<HTMLTextAreaElement>("blacklist-input").value = "gore\nscat";
      await load();

      expect($id<HTMLButtonElement>("blacklist-save").disabled).toBe(false);
      const event = new Event("beforeunload", { cancelable: true });
      window.dispatchEvent(event);
      expect(event.defaultPrevented).toBe(true);

      $id<HTMLButtonElement>("blacklist-save").click();
      await tick();
      expect(sentFields(fetch)).toEqual([["user[blacklisted_tags]", "gore\nscat"]]);
    });

    it("puts restored autosave controls back to the saved values, without saving them", async () => {
      const fetch = mockFetch();
      render();
      $id<HTMLInputElement>("hide").checked = false;
      $id<HTMLSelectElement>("per").value = "25";
      await load();

      expect($id<HTMLInputElement>("hide").checked).toBe(true);
      expect($id<HTMLSelectElement>("per").value).toBe("75");
      expect(fetch).not.toHaveBeenCalled();
    });

    it("saves a toggle changed after a restore against the server value", async () => {
      const fetch = mockFetch();
      render();
      $id<HTMLInputElement>("hide").checked = false;
      await load();

      toggle($id("hide")); // Back to the restored, unsaved state: a real change
      await tick();
      expect(sentFields(fetch)).toEqual([["user[hide_comments]", "0"]]);
    });

    it("does not mistake CRLF line breaks in the rendered text for a change", async () => {
      render();
      const textarea = $id<HTMLTextAreaElement>("blacklist-input");
      textarea.textContent = "gore\r\nscat";
      textarea.value = "gore\nscat"; // What browsers expose for that text
      await load();

      expect($id<HTMLButtonElement>("blacklist-save").disabled).toBe(true);
    });
  });

  it("never sends device settings or form plumbing", async () => {
    const fetch = mockFetch();
    render();
    await load();

    $id<HTMLSelectElement>("per").value = "25";
    $id("per").dispatchEvent(new Event("change", { bubbles: true }));
    await tick();

    const names = sentFields(fetch).map(([name]) => name);
    expect(names).toEqual(["user[per_page]"]);
  });
});

describe("SettingsStatus", () => {
  it("keeps errors until cleared, and flashes replace them", async () => {
    vi.useFakeTimers();
    const SettingsStatus = (await import("@/pages/users/edit/SettingsStatus")).default;
    const entry = document.createElement("settings-entry");

    SettingsStatus.show(entry, "Broken", { error: true });
    vi.advanceTimersByTime(10_000);
    expect(entry.getAttribute("data-status")).toBe("Broken");
    expect(entry.hasAttribute("data-status-error")).toBe(true);

    SettingsStatus.flash(entry);
    expect(entry.hasAttribute("data-status-error")).toBe(false);
    vi.advanceTimersByTime(2_000);
    expect(entry.hasAttribute("data-status")).toBe(false);
    vi.useRealTimers();
  });

  it("announces finished saves and errors, but not saves in progress", async () => {
    const SettingsStatus = (await import("@/pages/users/edit/SettingsStatus")).default;
    document.body.innerHTML = `
      <settings-entry id="entry"><settings-head> Per page </settings-head></settings-entry>
      <div class="settings-announcer" role="status" aria-live="polite"></div>`;
    const entry = $id("entry");
    const announcer = document.querySelector(".settings-announcer");

    SettingsStatus.show(entry, "Saving…", { busy: true });
    expect(entry.hasAttribute("data-status-busy")).toBe(true);
    expect(announcer.textContent).toBe("");

    SettingsStatus.flash(entry);
    expect(entry.hasAttribute("data-status-busy")).toBe(false);
    expect(announcer.textContent).toBe("Per page: Saved");

    SettingsStatus.show(entry, "is not included in the list", { error: true });
    expect(announcer.textContent).toBe("Per page: is not included in the list");
  });
});
