// users # settings

import ModuleRegistry from "@/utility/ModuleRegistry";
import State from "@/utility/StateUtils";

import DeviceSettings from "@/pages/users/edit/DeviceSettings";
import SettingsAutosave from "@/pages/users/edit/SettingsAutosave";
import SettingsNav from "@/pages/users/edit/SettingsNav";
import ShortcutSettings from "@/pages/users/edit/ShortcutSettings";

State.onReady(() => {
  void DeviceSettings.instance;
  void ShortcutSettings.instance; // Builds searchable entries, so it must run before SettingsNav applies ?find=
  void SettingsNav.instance;
  void SettingsAutosave.instance;
});

ModuleRegistry.register("v_users_settings");
