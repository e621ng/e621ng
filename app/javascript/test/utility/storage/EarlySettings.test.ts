import { describe, expect, it, vi } from "vitest";
import { setEarlySettings } from "../../helpers";
import Bundled from "@/utility/storage/early_settings.json";

async function load () {
  return (await import("@/utility/storage/EarlySettings")).default;
}

describe("EarlySettings", () => {
  it("uses the bundled defaults without a server manifest", async () => {
    const Early = await load();
    expect(Early).toEqual(Bundled);
  });

  it("applies server defaults by storage key", async () => {
    setEarlySettings({ "theme": "pony", "theme-logo": "default" });
    const Early = await load();

    expect(Early.Theme.Main.default).toBe("pony");
    expect(Early.Theme.Logo.default).toBe("default");
    expect(Early.Theme.Extra.default).toBe(Bundled.Theme.Extra.default);
    expect(Bundled.Theme.Main.default).toBe("hexagon"); // bundled copy untouched
  });

  it("falls back to the bundled defaults on a malformed manifest", async () => {
    const error = vi.spyOn(console, "error").mockImplementation(() => {});
    setEarlySettings({}, "{not json");
    const Early = await load();

    expect(Early).toEqual(Bundled);
    expect(error).toHaveBeenCalled();
  });
});
