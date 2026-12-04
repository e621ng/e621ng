import HTTP from "@/utility/HTTP";

import SettingsStatus from "./SettingsStatus";

type Snapshot = [string, string][];

interface EntryState {
  snapshot: Snapshot;
  saving: boolean;
  pending: boolean;
}

/**
 * Saves account settings one entry at a time.
 * Entries marked `autosave` save on change; long-form entries have their own Save button.
 * Without this module, the page falls back to submitting the whole form with the global Save button.
 */
export default class SettingsAutosave {

  /* ============================== */
  /* ===== Singleton pattern ====== */
  /* ============================== */

  private static _instance: SettingsAutosave | null = null;
  public static get instance (): SettingsAutosave {
    if (!SettingsAutosave._instance)
      SettingsAutosave._instance = new SettingsAutosave();
    return SettingsAutosave._instance;
  }


  /* ============================== */
  /* ======= Initialization ======= */
  /* ============================== */

  private readonly form: HTMLFormElement | null;
  private readonly url: string = "";
  private readonly states = new Map<HTMLElement, EntryState>();

  private constructor () {
    if (SettingsAutosave._instance)
      throw new Error("SettingsAutosave is a singleton class. Use SettingsAutosave.instance to access the instance.");

    // Logged-out users have no settings form
    this.form = document.querySelector<HTMLFormElement>("form.settings-content");
    if (!this.form) return;

    const action = new URL(this.form.action, window.location.href);
    this.url = action.pathname + ".json";

    // Browsers can restore form state from before a reload before this runs, so the saved
    // values come from the server-rendered markup rather than the controls' current state.
    for (const entry of this.form.querySelectorAll<HTMLElement>("settings-entry[autosave]")) {
      this.track(entry);
      // A restored autosave control holds a change that was never saved: show what the server has
      if (this.isDirty(entry)) this.restore(entry, this.states.get(entry).snapshot);
    }
    for (const button of this.form.querySelectorAll<HTMLButtonElement>("button[data-settings-save]")) {
      const entry = button.closest<HTMLElement>("settings-entry");
      if (!entry) continue;
      this.track(entry);
      this.updateSaveButton(entry); // Restored text stays, as unsaved
    }

    this.form.addEventListener("change", (event) => this.handleChange(event));
    this.form.addEventListener("input", (event) => {
      this.updateSaveButton(this.entryOf(event.target));
      this.dismissError(event);
    });
    // Errors cover the controls, so they go away once the user gets back to the entry
    this.form.addEventListener("pointerdown", (event) => this.dismissError(event));
    this.form.addEventListener("focusin", (event) => this.dismissError(event));
    this.form.addEventListener("submit", (event) => this.handleSubmit(event));
    this.form.addEventListener("keydown", (event) => this.handleEnter(event));
    window.addEventListener("beforeunload", (event) => {
      if (!this.hasUnsavedText()) return;
      event.preventDefault();
      event.returnValue = ""; // Required by older browsers
    });

    // Last: hides the global Save button, so it stays visible if anything above failed
    this.form.dataset.autosave = "ready";
  }


  /* ============================== */
  /* ========== Saving ============ */
  /* ============================== */

  /** Saves every named control in the entry. Only one request per entry runs at a time. */
  public async saveEntry (entry: HTMLElement): Promise<void> {
    const state = this.states.get(entry);
    if (!state) return;
    if (state.saving) {
      state.pending = true;
      return;
    }

    state.saving = true;
    state.pending = false;
    SettingsStatus.show(entry, "Saving…", { busy: true });
    this.updateSaveButton(entry);

    const values = this.valuesOf(entry);
    const body = new FormData();
    for (const [name, value] of values) body.append(name, value);

    let error: string | null = null;
    try {
      const response = await HTTP.request(this.url, { method: "PATCH", body, headers: { Accept: "application/json" } });
      if (!response.ok) error = await this.errorMessage(entry, response);
    } catch {
      error = "Failed to save. Check your connection.";
    }
    state.saving = false;

    if (error) {
      state.pending = false;
      if (entry.hasAttribute("autosave")) this.restore(entry, state.snapshot);
      SettingsStatus.show(entry, error, { error: true });
      this.updateSaveButton(entry);
      return;
    }

    state.snapshot = values;
    this.updateAvatarCrop(entry, values);
    // Repeated clicks or Enter presses can queue a save of the values that were just sent
    if (state.pending && this.isDirty(entry)) {
      void this.saveEntry(entry);
      return;
    }
    SettingsStatus.flash(entry);
    this.updateSaveButton(entry);
  }


  /* ============================== */
  /* ========== Events ============ */
  /* ============================== */

  private handleChange (event: Event): void {
    const entry = this.entryOf(event.target);
    if (!entry) return;

    // A text field saved with Enter still fires a change on blur
    if (entry.hasAttribute("autosave")) {
      if (this.isDirty(entry) || this.states.get(entry)?.saving) void this.saveEntry(entry);
    } else this.updateSaveButton(entry);
  }

  // The settings form must only be submitted by the global Save button, which is hidden once this has loaded
  private handleSubmit (event: SubmitEvent): void {
    const submitter = event.submitter as HTMLElement | null;
    if (submitter && !submitter.closest("settings-entry")) return;

    event.preventDefault();
    const entry = this.entryOf(submitter);
    if (entry && this.isDirty(entry)) void this.saveEntry(entry);
  }

  // Enter in a text field would submit the form with its first submit button, which belongs to some other entry
  private handleEnter (event: KeyboardEvent): void {
    if (event.key !== "Enter" || !(event.target instanceof HTMLInputElement)) return;
    const entry = this.entryOf(event.target);
    if (!entry) return;

    event.preventDefault();
    if (this.isDirty(entry)) void this.saveEntry(entry);
  }


  /* ============================== */
  /* ========== Helpers =========== */
  /* ============================== */

  private track (entry: HTMLElement): void {
    this.states.set(entry, { snapshot: this.defaultValuesOf(entry), saving: false, pending: false });
  }

  private entryOf (target: EventTarget | null): HTMLElement | null {
    if (!(target instanceof Element)) return null;
    const entry = target.closest<HTMLElement>("settings-entry");
    return entry && this.states.has(entry) ? entry : null;
  }

  /** The entry's part of the form data: includes Rails' hidden checkbox fields, skips disabled controls. */
  private valuesOf (entry: HTMLElement): Snapshot {
    const names = new Set<string>();
    for (const control of entry.querySelectorAll<HTMLInputElement>("input[name], select[name], textarea[name]"))
      names.add(control.name);

    const values: Snapshot = [];
    for (const [name, value] of new FormData(this.form))
      if (names.has(name) && typeof value === "string") values.push([name, value]);
    return values;
  }

  /** Same shape as valuesOf, but from the values the page was rendered with. */
  private defaultValuesOf (entry: HTMLElement): Snapshot {
    const values: Snapshot = [];
    for (const control of entry.querySelectorAll<HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement>("input[name], select[name], textarea[name]")) {
      if (control.disabled) continue;

      if (control instanceof HTMLSelectElement) {
        const options = Array.from(control.options);
        const selected = options.filter((option) => option.defaultSelected);
        // Without a selected attribute, a single select falls back to its first option
        if (selected.length === 0 && !control.multiple && options.length > 0) selected.push(options[0]);
        for (const option of selected) values.push([control.name, option.value]);
      } else if (control instanceof HTMLInputElement && (control.type === "checkbox" || control.type === "radio")) {
        if (control.defaultChecked) values.push([control.name, control.value]);
      } else if (control instanceof HTMLTextAreaElement) {
        // defaultValue is the raw text; value (and so FormData) normalizes line breaks to \n
        values.push([control.name, control.defaultValue.replace(/\r\n?/g, "\n")]);
      } else values.push([control.name, control.defaultValue]);
    }
    return values;
  }

  private isDirty (entry: HTMLElement): boolean {
    const state = this.states.get(entry);
    return !!state && JSON.stringify(this.valuesOf(entry)) !== JSON.stringify(state.snapshot);
  }

  /** Puts the controls back to the last saved values. */
  private restore (entry: HTMLElement, snapshot: Snapshot): void {
    for (const control of entry.querySelectorAll<HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement>("input[name], select[name], textarea[name]")) {
      const saved = snapshot.filter(([name]) => name === control.name).map(([, value]) => value);
      if (control instanceof HTMLInputElement && (control.type === "checkbox" || control.type === "radio"))
        control.checked = saved.includes(control.value);
      else if (!(control instanceof HTMLInputElement && control.type === "hidden") && saved.length > 0)
        control.value = saved[saved.length - 1];
    }
  }

  private dismissError (event: Event): void {
    const entry = this.entryOf(event.target);
    if (entry?.hasAttribute("data-status-error")) SettingsStatus.clear(entry);
  }

  private updateSaveButton (entry: HTMLElement | null): void {
    const button = entry?.querySelector<HTMLButtonElement>("button[data-settings-save]");
    if (button) button.disabled = this.states.get(entry)?.saving || !this.isDirty(entry);
  }

  /**
   * Validation errors name their field, unless the entry has only that one field.
   * Keys are attribute paths (`per_page`, `dmail_filter.words`); `base` errors have no field.
   */
  private async errorMessage (entry: HTMLElement, response: Response): Promise<string> {
    const body = await response.clone().json().catch(() => null);
    const errors = body?.errors;
    if (!errors || typeof errors !== "object" || Array.isArray(errors))
      return HTTP.errorMessage(response, "Failed to save");

    const fields = Array.from(
      entry.querySelectorAll<HTMLInputElement>("input[name]:not([type='hidden']), select[name], textarea[name]"),
      (control) => control.name.replace(/^user\[/, "").replace(/\]\[/g, ".").replace(/\]$/, ""),
    );
    const messages: string[] = [];
    for (const [key, list] of Object.entries(errors)) {
      for (const message of [list].flat()) {
        if (typeof message !== "string" || !message) continue;
        if (key === "base" || (fields.length === 1 && fields[0] === key)) messages.push(message);
        else messages.push(`${SettingsAutosave.humanize(key)} ${message}`);
      }
    }
    return messages.length > 0 ? messages.join("; ") : HTTP.errorMessage(response, "Failed to save");
  }

  private static humanize (key: string): string {
    const text = key.replace(/[._]/g, " ");
    return text.charAt(0).toUpperCase() + text.slice(1);
  }

  // The Crop button is rendered only once an avatar is saved
  private updateAvatarCrop (entry: HTMLElement, values: Snapshot): void {
    const crop = entry.querySelector<HTMLElement>("[data-avatar-crop]");
    if (!crop) return;

    const hasAvatar = values.some(([name, value]) => name === "user[avatar_id]" && value.trim() !== "");
    crop.hidden = !hasAvatar;
    entry.classList.toggle("with-buttons", hasAvatar);
  }

  private hasUnsavedText (): boolean {
    for (const entry of this.states.keys())
      if (entry.isConnected && !entry.hasAttribute("autosave") && this.isDirty(entry)) return true;
    return false;
  }
}
