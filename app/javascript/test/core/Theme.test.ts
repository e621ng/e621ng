import { beforeEach, describe, expect, it } from "vitest";

async function load () {
  return (await import("@/core/Theme")).default;
}

describe("Theme.set", () => {
  beforeEach(() => {
    for (const attr of [...document.body.getAttributeNames()])
      document.body.removeAttribute(attr);
    document.body.className = "";
  });

  it("writes the manifest attribute name for the navbar", async () => {
    const Theme = await load();
    Theme.set("Theme", "Navbar", "bottom");

    expect(document.body.dataset.thNav).toBe("bottom");
    expect(document.body.hasAttribute("data-th-navbar")).toBe(false);
    expect(localStorage.getItem("theme-nav")).toBe("bottom");
  });

  it("does not mirror settings outside the manifest onto the body", async () => {
    const Theme = await load();
    Theme.set("Theme", "Gestures", true);
    Theme.set("Posts", "WikiExcerpt", 2);

    expect(document.body.getAttributeNames().filter((name) => name.startsWith("data-"))).toEqual([]);
  });

  it("reads values from the right storage group, with their stored type", async () => {
    const Theme = await load();
    Theme.set("Posts", "WikiExcerpt", "2");
    expect(Theme.get("Posts", "WikiExcerpt")).toBe(2);

    Theme.set("Theme", "StickyHeader", true);
    expect(Theme.get("Theme", "StickyHeader")).toBe(true);
    expect(document.body.dataset.thStickyheader).toBe("true");
  });

  it("leaves main/extra unset on the static homepage", async () => {
    document.body.className = "c-static a-home";
    const Theme = await load();
    Theme.set("Theme", "Main", "pony");
    Theme.set("Theme", "Extra", "stars");
    Theme.set("Theme", "Palette", "deut");

    expect(document.body.hasAttribute("data-th-main")).toBe(false);
    expect(document.body.hasAttribute("data-th-extra")).toBe(false);
    expect(document.body.dataset.thPalette).toBe("deut");
    expect(localStorage.getItem("theme")).toBe("pony");
  });
});

describe("Theme.isSetting", () => {
  it("accepts plain settings in the device groups", async () => {
    const Theme = await load();
    expect(Theme.isSetting("Theme", "Main")).toBe(true);
    expect(Theme.isSetting("Posts", "VideoAutoPlay")).toBe(true);
    expect(Theme.isSetting("Site", "Events")).toBe(true);
  });

  it("rejects unknown groups, unknown keys and nested objects", async () => {
    const Theme = await load();
    expect(Theme.isSetting("Blacklist", "Collapsed")).toBe(false);
    expect(Theme.isSetting("Theme", "Bogus")).toBe(false);
    expect(Theme.isSetting("Posts", "Video")).toBe(false);
  });
});
