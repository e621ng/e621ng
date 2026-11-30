import SettingsSync from "@/core/SettingsSync";
import Page from "@/utility/Page";
import CStorage from "@/utility/storage/Cookie";
import Early from "@/utility/storage/early_settings.json";
import LStorage from "@/utility/storage/Local";

const Theme = {};

Theme.Values = {
  "Theme": ["Main", "Extra", "Palette", "Font", "StickyHeader", "Navbar", "Gestures", "Logo"],
  "Posts": ["WikiExcerpt", "StickySearch", "AutocompleteCache", "VideoPlayer", "VideoAutoPlay"],
  "Site": ["Events", "TimeSwitch"],
};

// The one way to change a theme-page setting, so every change also reaches SettingsSync
Theme.set_setting = function (label, one, value) {
  const previous = LStorage[label][one];
  // Same coercion as LocalStorageProvider.set, done here so the value sent to the server is
  // the one the user picked rather than whatever shared storage holds after the write
  if (typeof previous === "boolean" && typeof value !== "boolean") value = value === "true";
  else if (typeof previous === "number" && typeof value !== "number") value = Number(value);

  LStorage[label][one] = value;
  SettingsSync.notifyLocalChange(label, one, value, previous);

  // Only settings in the manifest are mirrored onto <body>
  const entry = Early[label]?.[one];
  if (!entry) return;
  if (entry.skipOnStaticHome && $("body").is(".c-static.a-home")) return;
  $("body").attr("data-" + entry.attr, value);
};

for (const [label, settings] of Object.entries(Theme.Values)) {
  for (const one of settings) {
    Object.defineProperty(Theme, one, {
      get () { return LStorage[label][one]; },
      set (value) { Theme.set_setting(label, one, value); },
    });
  }
}

Theme.initialize_selector = function () {
  // Any modern browser should support localStorage.
  if (!LStorage.provider.isAvailable) {
    $("#no_save_warning").show();
    return false;
  }

  for (const [label, settings] of Object.entries(Theme.Values)) {
    for (const one of settings)
      $(`#${label}_${one}`)
        .val(LStorage[label][one] + "")
        .on("change", (event) => {
          const data = event.target.value;
          Theme[one] = data;
        });
  }
};

Theme.initialize_buttons = function () {
  if (!LStorage.provider.isAvailable) return;

  if (CStorage.Site.MascotID !== 0) {
    $("#mascot-state").show();
    $("#mascot-value").text(CStorage.Site.MascotID);
    $("#mascot-reset").on("click", () => {
      CStorage.Site.MascotID = 0;
      $("#mascot-state").hide();
    });
  }

  if (LStorage.Posts.Recommendations === "closed") {
    $("#recommended-state").show();
    $("#recommended-reset").on("click", () => {
      LStorage.Posts.Recommendations = "artist";
      $("#recommended-state").hide();
    });
  }
};

Theme.update_meta_theme_color = function () {
  const metaTag = document.querySelector('meta[name="theme-color"]');
  if (!metaTag) return;
  const color = getComputedStyle(document.body).backgroundColor;
  if (color) metaTag.content = color;
};

$(() => {
  Theme.update_meta_theme_color();
  if (Page.matches("static", "theme")) {
    Theme.initialize_selector();
    Theme.initialize_buttons();
  }
});

export default Theme;
