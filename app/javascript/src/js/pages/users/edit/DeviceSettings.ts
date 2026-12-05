import Theme from "@/core/Theme";
import Logger from "@/utility/Logger";
import CStorage from "@/utility/storage/Cookie";
import LStorage from "@/utility/storage/Local";

import SettingsStatus from "./SettingsStatus";

type SettingControl = HTMLInputElement | HTMLSelectElement;

/**
 * Binds the browser-stored settings on the settings page (Appearance, Device).
 * Controls are rendered disabled, and only enabled once their stored value has been loaded.
 */
export default class DeviceSettings {

  /* ============================== */
  /* ===== Singleton pattern ====== */
  /* ============================== */

  private static _instance: DeviceSettings | null = null;
  public static get instance (): DeviceSettings {
    if (!DeviceSettings._instance)
      DeviceSettings._instance = new DeviceSettings();
    return DeviceSettings._instance;
  }


  /* ============================== */
  /* ======= Initialization ======= */
  /* ============================== */

  private static Logger = new Logger("DeviceSettings");

  private constructor () {
    if (DeviceSettings._instance)
      throw new Error("DeviceSettings is a singleton class. Use DeviceSettings.instance to access the instance.");

    const controls = Array.from(document.querySelectorAll<SettingControl>("[data-local-setting]"));
    if (controls.length === 0) return;

    if (!LStorage.provider.isAvailable) {
      for (const warning of document.querySelectorAll<HTMLElement>(".device-storage-unavailable"))
        warning.hidden = false;
      return;
    }

    for (const control of controls) this.bindControl(control);
    this.bindMascotReset();
  }


  /* ============================== */
  /* ======== Class Methods ======= */
  /* ============================== */

  private bindControl (control: SettingControl): void {
    const [group, key] = (control.dataset.localSetting ?? "").split(".");
    if (!Theme.isSetting(group, key)) {
      DeviceSettings.Logger.error(`Unknown setting: ${control.dataset.localSetting}`);
      return;
    }

    const isToggle = control instanceof HTMLInputElement && control.type === "checkbox";
    const value = Theme.get(group, key);
    if (isToggle) control.checked = value === true;
    else control.value = String(value);

    control.addEventListener("change", () => {
      Theme.set(group, key, isToggle ? control.checked : control.value);
      SettingsStatus.flash(control.closest("settings-entry"));
    });
    control.disabled = false;
  }

  /** The home page mascot is pinned in a cookie once picked. Unpinning makes it random again. */
  private bindMascotReset (): void {
    const button = document.querySelector<HTMLButtonElement>("button[data-device-reset='mascot']");
    const hint = document.querySelector<HTMLElement>("[data-device-reset-value='mascot']");
    if (!button) return;

    const mascot = CStorage.Site.MascotID;
    if (!mascot) return;

    if (hint) hint.textContent = `Pinned to mascot #${mascot}.`;
    button.disabled = false;
    button.addEventListener("click", () => {
      CStorage.Site.MascotID = 0;
      if (hint) hint.textContent = "A random mascot is shown on every visit.";
      button.disabled = true;
      SettingsStatus.flash(button.closest("settings-entry"));
    });
  }
}
