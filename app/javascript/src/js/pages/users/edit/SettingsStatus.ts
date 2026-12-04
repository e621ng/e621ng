/** Short-lived status indicator on a settings entry ("Saved", errors). */
export default class SettingsStatus {

  private static timers = new WeakMap<HTMLElement, number>();

  /** Shows `text` on the entry for `duration` milliseconds. */
  public static flash (entry: HTMLElement | null, text = "Saved", duration = 2000): void {
    if (!entry) return;

    window.clearTimeout(SettingsStatus.timers.get(entry));
    entry.setAttribute("data-status", text);
    SettingsStatus.timers.set(entry, window.setTimeout(() => {
      entry.removeAttribute("data-status");
      SettingsStatus.timers.delete(entry);
    }, duration));
  }
}
