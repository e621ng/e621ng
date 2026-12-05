/** Status overlay on a settings entry ("Saving…", "Saved", errors). */
export default class SettingsStatus {

  private static timers = new WeakMap<HTMLElement, number>();

  /** Shows `text` on the entry for `duration` milliseconds. */
  public static flash (entry: HTMLElement | null, text = "Saved", duration = 2000): void {
    if (!entry) return;

    SettingsStatus.show(entry, text);
    SettingsStatus.timers.set(entry, window.setTimeout(() => SettingsStatus.clear(entry), duration));
  }

  /**
   * Shows `text` on the entry until it is cleared or replaced.
   * A `busy` status appears after a short delay, so fast saves don't flicker, and blocks clicks on the entry.
   */
  public static show (entry: HTMLElement | null, text: string, { error = false, busy = false } = {}): void {
    if (!entry) return;

    SettingsStatus.cancelTimer(entry);
    entry.setAttribute("data-status", text);
    entry.toggleAttribute("data-status-error", error);
    entry.toggleAttribute("data-status-busy", busy);
    if (!busy) SettingsStatus.announce(entry, text);
  }

  public static clear (entry: HTMLElement | null): void {
    if (!entry) return;

    SettingsStatus.cancelTimer(entry);
    entry.removeAttribute("data-status");
    entry.removeAttribute("data-status-error");
    entry.removeAttribute("data-status-busy");
  }

  private static cancelTimer (entry: HTMLElement): void {
    window.clearTimeout(SettingsStatus.timers.get(entry));
    SettingsStatus.timers.delete(entry);
  }

  // The overlay is generated content, which screen readers skip
  private static announce (entry: HTMLElement, text: string): void {
    const region = document.querySelector(".settings-announcer");
    if (!region) return;

    const label = entry.querySelector("settings-head")?.textContent?.trim();
    region.textContent = label ? `${label}: ${text}` : text;
  }
}
