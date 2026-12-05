import Hotkeys from "@/core/hotkeys";
import HotkeysConfig from "@/core/hotkeys/HotkeysConfig";
import * as Types from "@/core/hotkeys/Types";
import CurrentUser from "@/models/CurrentUser";

import SettingsStatus from "./SettingsStatus";

type DefinitionList = Record<string, Types.HotkeyBindingsList>;

/**
 * Builds the key binding list on the settings page, and handles rebinding.
 * Each binding is a <settings-entry> with search keywords, so it must be built before SettingsNav applies `?find=`.
 */
export default class ShortcutSettings {

  /* ============================== */
  /* ===== Singleton pattern ====== */
  /* ============================== */

  private static _instance: ShortcutSettings | null = null;
  public static get instance (): ShortcutSettings {
    if (!ShortcutSettings._instance)
      ShortcutSettings._instance = new ShortcutSettings();
    return ShortcutSettings._instance;
  }


  /* ============================== */
  /* ======== Definitions ========= */
  /* ============================== */

  /** Keys that cancel a rebind and clear the binding. */
  public static readonly AbortKeys = ["Escape", "|"];

  public static readonly Definitions: DefinitionList = {
    "General": {
      "Search":           "search",
      "Edit":             "edit",
      "Previous":         "prev",
      "Next":             "next",
      "Scroll Up":        "scroll-up",
      "Scroll Down":      "scroll-down",
      "Mark as Read":     "mark-read",
      "History":          "history",
      "Toggle Blacklist": "blacklist",
    },

    "Posts": {
      "Vote Up":          "upvote",
      "Vote Down":        "downvote",
      "Add Favorite":     "favorite-add",
      "Remove Favorite":  "favorite-del",
      "Toggle Favorite":  "favorite",
      "Random Post":      "random",
      "Add Note":         "note",
      "Toggle Notes":     "note-toggle",
      "Resize":           "resize",

      "Fullscreen":       "fullscreen",
      "Download":         "download",
      "Add to Set":       "add-to-set",
      "Add to Pool":      "add-to-pool",

      "Toggle Related":   "postrel",
      "Recommendations":  "postrec",
    },

    "Reverse Image Search": {
      "IQDB":             "iqdb",
      "Google":           "ris-google",
      "SauceNAO":         "ris-saucenao",
      "Derpibooru":       "ris-derpi",
      "Yandex":           "ris-yandex",
      "FuzzySearch":      "ris-fzsearch",
      "Fluffle":          "ris-fluffle",
      "Inkbunny":         "ris-inkbunny",
    },
  };

  public static readonly PrivilegedDefs: DefinitionList = {
    "Tag Scripts": {
      "Script 1":         "tag-script-1",
      "Script 2":         "tag-script-2",
      "Script 3":         "tag-script-3",
      "Script 4":         "tag-script-4",
      "Script 5":         "tag-script-5",
      "Script 6":         "tag-script-6",
      "Script 7":         "tag-script-7",
      "Script 8":         "tag-script-8",
      "Script 9":         "tag-script-9",
    },
  };

  public static readonly JanitorDefs: DefinitionList = {
    "Approval": {
      "Approve":          "approve",
      "Approve & Prev":   "approve-prev",
      "Approve & Next":   "approve-next",
    },
  };


  /* ============================== */
  /* ======= Initialization ======= */
  /* ============================== */

  private readonly wrapper: HTMLElement | null;
  private readonly editable: boolean;

  private constructor () {
    if (ShortcutSettings._instance)
      throw new Error("ShortcutSettings is a singleton class. Use ShortcutSettings.instance to access the instance.");

    this.wrapper = document.querySelector<HTMLElement>("[data-shortcut-settings]");
    if (!this.wrapper) return;

    // Without storage, bindings can be shown but not changed
    this.editable = HotkeysConfig.provider.isAvailable;
    if (!this.editable)
      for (const warning of document.querySelectorAll<HTMLElement>("#settings-shortcuts .device-storage-unavailable"))
        warning.hidden = false;

    this.build(ShortcutSettings.Definitions);
    if (CurrentUser.is.privileged) this.build(ShortcutSettings.PrivilegedDefs);
    if (CurrentUser.is.janitor) this.build(ShortcutSettings.JanitorDefs);

    if (!this.editable) return;
    this.wrapper.addEventListener("click", (event) => {
      const button = (event.target as HTMLElement).closest<HTMLButtonElement>("button.hotkey-rebind, button.hotkey-reset");
      if (!button) return;

      event.preventDefault();
      button.blur();
      if (button.classList.contains("hotkey-rebind")) this.startRebind(button);
      else this.reset(button.dataset.action as Types.HotkeyAction);
    });

    // Moving focus elsewhere (e.g. into a text field) abandons a pending rebind
    document.addEventListener("focusin", (event) => {
      const pending = this.pendingButton();
      if (pending && event.target !== pending) this.cancelPending();
    });
  }


  /* ============================== */
  /* ========= Building =========== */
  /* ============================== */

  private build (list: DefinitionList): void {
    const resetIcon = document.querySelector<HTMLTemplateElement>("template#shortcut-reset-icon");

    for (const [category, definitions] of Object.entries(list)) {
      const groupName = "shortcuts-" + category.toLowerCase().replace(/[^a-z0-9]+/g, "-");

      const group = document.createElement("settings-group");
      group.setAttribute("name", groupName);
      group.textContent = category;
      this.wrapper.append(group);

      for (const [name, action] of Object.entries(definitions)) {
        const entry = document.createElement("settings-entry");
        entry.classList.add("shortcut-entry");
        entry.setAttribute("group", groupName);
        entry.setAttribute("search", `keyboard shortcut shortcuts hotkey hotkeys key binding ${category} ${name} ${action}`.toLowerCase());

        const head = document.createElement("settings-head");
        head.textContent = name;

        const body = document.createElement("settings-body");
        body.classList.add("hotkey-keys");
        body.dataset.action = action;

        // getKeys always returns at least two slots, padded with empty strings
        Hotkeys.getKeys(action).forEach((key, index) => {
          const button = this.button("hotkey-rebind", action);
          button.dataset.index = index + "";
          button.title = key;
          button.textContent = key;
          body.append(button);
        });

        const reset = this.button("hotkey-reset", action);
        reset.title = "Reset to default";
        reset.setAttribute("aria-label", `Reset ${name} to default`);
        if (resetIcon) reset.append(resetIcon.content.cloneNode(true));
        body.append(reset);

        entry.append(head, body);
        this.wrapper.append(entry);
        this.updateDefaultState(action);
      }
    }
  }

  // Buttons sit inside the settings form when logged in, so they must not submit it
  private button (className: string, action: string): HTMLButtonElement {
    const button = document.createElement("button");
    button.type = "button";
    button.className = className;
    button.dataset.action = action;
    button.disabled = !this.editable;
    return button;
  }


  /* ============================== */
  /* ========= Rebinding ========== */
  /* ============================== */

  /** Waits for a key combination, and saves it once every key is released. */
  private startRebind (button: HTMLButtonElement): void {
    this.cancelPending(); // Only one rebind at a time

    const $document = $(document);
    const action = button.dataset.action as Types.HotkeyAction;
    button.dataset.old = button.textContent ?? "";
    button.dataset.ready = "true";
    button.textContent = "...";

    // Hotkeys fires these with jQuery's trigger, so they need jQuery listeners
    let binding = "";
    $document.on("e6.hotkeys.keydown.bind", (_event, keys: Set<string>) => {
      if (ShortcutSettings.isTyping()) return;
      if ([...keys].some((key) => ShortcutSettings.AbortKeys.includes(key))) {
        $document.off("e6.hotkeys.keyup.bind e6.hotkeys.keydown.bind");
        this.endRebind(button, "");
        this.save(action);
        return;
      }

      binding = HotkeysConfig.toKeybindString([...keys]);
      button.textContent = binding;
    });

    $document.on("e6.hotkeys.keyup.bind", (_event, keys: Set<string>) => {
      if (ShortcutSettings.isTyping()) return;
      if (keys.size !== 0) return;
      // Hotkeys also fires an empty keyup when the window loses focus, before any key was pressed
      if (!binding) return;

      $document.off("e6.hotkeys.keyup.bind e6.hotkeys.keydown.bind");
      this.endRebind(button, binding);
      this.save(action);
    });
  }

  private pendingButton (): HTMLButtonElement | null {
    return this.wrapper.querySelector<HTMLButtonElement>("button.hotkey-rebind[data-ready]");
  }

  /** Stops listening for a rebind, and restores the previous value of the pending button, if any. */
  private cancelPending (): void {
    $(document).off("e6.hotkeys.keyup.bind e6.hotkeys.keydown.bind");
    const pending = this.pendingButton();
    if (pending) this.endRebind(pending, pending.dataset.old ?? "");
  }

  // Hotkeys reports keys typed into text fields too
  private static isTyping (): boolean {
    return document.activeElement?.matches("input, textarea, select, [contenteditable]") ?? false;
  }

  private endRebind (button: HTMLButtonElement, value: string): void {
    button.textContent = value;
    button.title = value;
    delete button.dataset.ready;
    delete button.dataset.old;
  }

  /** Stores the bindings currently shown for the action. */
  private save (action: Types.HotkeyAction): void {
    const keys = Array.from(this.wrapper.querySelectorAll<HTMLButtonElement>(`button.hotkey-rebind[data-action="${action}"]`))
      .map((button) => button.textContent ?? "")
      .filter(Boolean);

    HotkeysConfig.Keys[action] = keys.join("|");
    Hotkeys.rebuildKeyIndexes();
    this.updateDefaultState(action);
    SettingsStatus.flash(this.entryFor(action));
  }

  private reset (action: Types.HotkeyAction): void {
    if (!(action in HotkeysConfig.Defaults)) return;
    this.cancelPending();

    HotkeysConfig.Keys[action] = HotkeysConfig.Defaults[action];
    Hotkeys.rebuildKeyIndexes();

    const keys = Hotkeys.getKeys(action);
    this.wrapper.querySelectorAll<HTMLButtonElement>(`button.hotkey-rebind[data-action="${action}"]`).forEach((button, index) => {
      this.endRebind(button, keys[index] ?? "");
    });
    this.updateDefaultState(action);
    SettingsStatus.flash(this.entryFor(action));
  }

  private updateDefaultState (action: Types.HotkeyAction): void {
    const body = this.wrapper.querySelector<HTMLElement>(`.hotkey-keys[data-action="${action}"]`);
    if (body) body.dataset.default = (HotkeysConfig.Keys[action] === HotkeysConfig.Defaults[action]) + "";
  }

  private entryFor (action: Types.HotkeyAction): HTMLElement | null {
    return this.wrapper.querySelector<HTMLElement>(`.hotkey-keys[data-action="${action}"]`)?.closest("settings-entry") ?? null;
  }
}
