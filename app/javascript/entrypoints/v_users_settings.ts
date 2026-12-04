// users # settings

import ModuleRegistry from "@/utility/ModuleRegistry";
import State from "@/utility/StateUtils";

import DeviceSettings from "@/pages/users/edit/DeviceSettings";
import SettingsNav from "@/pages/users/edit/SettingsNav";

State.onReady(() => {
  void DeviceSettings.instance;
  void SettingsNav.instance;
});

ModuleRegistry.register("v_users_settings");
