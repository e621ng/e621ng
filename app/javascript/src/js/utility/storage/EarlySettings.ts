import Bundled from "./early_settings.json";

/**
 * Settings applied to <body> before first paint (see layouts/_theme_include).
 * Defaults can differ per site, so they are read from the manifest the server
 * rendered onto the inline script. Falls back to the bundled values.
 */
const Early: typeof Bundled = JSON.parse(JSON.stringify(Bundled));

try {
  const raw = document.getElementById("early-settings")?.dataset.settings;
  if (raw) {
    const defaults = new Map<string, unknown>();
    for (const entry of JSON.parse(raw)) defaults.set(entry.key, entry.default);

    for (const group of Object.values(Early))
      for (const entry of Object.values(group) as { key: string, default: unknown }[])
        if (defaults.has(entry.key)) entry.default = defaults.get(entry.key);
  }
} catch (error) {
  console.error("Failed to read site theme defaults", error);
}

export default Early;
