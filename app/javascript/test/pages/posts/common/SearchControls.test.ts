import { describe, expect, it, vi } from "vitest";

async function load () {
  const SearchControls = (await import("@/pages/posts/common/SearchControls")).default;
  const LStorage = (await import("@/utility/storage/Local")).default;
  return { SearchControls, LStorage };
}

describe("SearchControls", () => {
  it("toggles fullscreen and remembers it", async () => {
    document.body.innerHTML = "<button id=\"toggle-fullscreen\"></button>";
    const { SearchControls, LStorage } = await load();
    void SearchControls.instance;
    expect(document.body.dataset.stFullscreen).toBe("false");

    document.getElementById("toggle-fullscreen").click();
    expect(document.body.dataset.stFullscreen).toBe("true");
    expect(document.getElementById("toggle-fullscreen").classList.contains("active")).toBe(true);
    expect(LStorage.Posts.Fullscreen).toBe(true);
  });

  it("saves the sticky search toggle through the synchronization-aware theme setter", async () => {
    document.body.innerHTML = "<input type=\"checkbox\" id=\"ssc-sticky-searchbar\">";
    const SettingsSync = (await import("@/core/SettingsSync")).default;
    const notify = vi.spyOn(SettingsSync, "notifyLocalChange").mockResolvedValue();
    const { SearchControls, LStorage } = await load();
    void SearchControls.instance;

    const checkbox = document.getElementById("ssc-sticky-searchbar") as HTMLInputElement;
    checkbox.checked = true;
    checkbox.dispatchEvent(new Event("change", { bubbles: true }));

    expect(LStorage.Posts.StickySearch).toBe(true);
    expect(document.body.dataset.stStickysearch).toBe("true");
    expect(notify).toHaveBeenCalledWith("Posts", "StickySearch", true, false);
  });

  it("binds once, however often it is requested", async () => {
    document.body.innerHTML = "<button id=\"toggle-fullscreen\"></button>";
    const { SearchControls } = await load();
    expect(SearchControls.instance).toBe(SearchControls.instance);

    document.getElementById("toggle-fullscreen").click();
    expect(document.body.dataset.stFullscreen).toBe("true");
  });
});
