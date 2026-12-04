import Early from "@/utility/storage/EarlySettings";
import LStorage from "@/utility/storage/Local";

/** Storage groups that hold plain device settings. */
export type ThemeGroup = "Theme" | "Posts" | "Site";
export type ThemeValue = string | number | boolean;

const Groups: ThemeGroup[] = ["Theme", "Posts", "Site"];

/**
 * Device-level settings stored in localStorage.
 * Settings listed in the early-settings manifest are also mirrored onto <body>, so changes apply immediately.
 */
export default class Theme {

  /** True if `group.key` names a plain (string / number / boolean) setting. */
  public static isSetting (group: string, key: string): group is ThemeGroup {
    if (!(Groups as string[]).includes(group)) return false;

    const storage = LStorage[group as ThemeGroup] as Record<string, unknown>;
    if (!(key in storage)) return false;
    return ["string", "number", "boolean"].includes(typeof storage[key]);
  }

  public static get (group: ThemeGroup, key: string): ThemeValue {
    return (LStorage[group] as Record<string, ThemeValue>)[key];
  }

  /** Saves the setting, and mirrors it onto <body> if it is in the manifest. */
  public static set (group: ThemeGroup, key: string, value: ThemeValue): void {
    (LStorage[group] as Record<string, ThemeValue>)[key] = value;

    const entry = (Early as Record<string, Record<string, { attr: string, skipOnStaticHome?: boolean }>>)[group]?.[key];
    if (!entry) return;

    // The static home page always shows the default theme
    const body = document.body;
    if (entry.skipOnStaticHome && body.classList.contains("c-static") && body.classList.contains("a-home")) return;
    body.setAttribute(`data-${entry.attr}`, String(value));
  }

  /** Matches the browser UI color to the current theme's background. */
  public static updateMetaThemeColor (): void {
    const metaTag = document.querySelector<HTMLMetaElement>('meta[name="theme-color"]');
    if (!metaTag) return;

    const color = getComputedStyle(document.body).backgroundColor;
    if (color) metaTag.content = color;
  }
}
