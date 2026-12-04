/** Status indicator on a settings entry ("Saving…", "Saved", errors). */
export default class SettingsStatus {

  private static timers = new WeakMap<HTMLElement, number>();

  /** Shows `text` on the entry for `duration` milliseconds. */
  public static flash (entry: HTMLElement | null, text = "Saved", duration = 2000): void {
    if (!entry) return;

    SettingsStatus.show(entry, text);
    SettingsStatus.timers.set(entry, window.setTimeout(() => SettingsStatus.clear(entry), duration));
  }

  /** Shows `text` on the entry until it is cleared or replaced. */
  public static show (entry: HTMLElement | null, text: string, { error = false } = {}): void {
    if (!entry) return;

    SettingsStatus.cancelTimer(entry);
    entry.setAttribute("data-status", text);
    entry.toggleAttribute("data-status-error", error);
  }

  public static clear (entry: HTMLElement | null): void {
    if (!entry) return;

    SettingsStatus.cancelTimer(entry);
    entry.removeAttribute("data-status");
    entry.removeAttribute("data-status-error");
  }

  private static cancelTimer (entry: HTMLElement): void {
    window.clearTimeout(SettingsStatus.timers.get(entry));
    SettingsStatus.timers.delete(entry);
  }
}
