import { afterEach, describe, expect, it, vi } from "vitest";
import { setSiteData } from "../helpers";

// Registers a listener on the "search" action (default key: Q) and presses Q
async function pressSearch (): Promise<ReturnType<typeof vi.fn>> {
  const Hotkeys = (await import("@/core/hotkeys")).default;
  const listener = vi.fn();
  Hotkeys.register("search", listener);

  document.dispatchEvent(new KeyboardEvent("keydown", { key: "q", bubbles: true }));
  document.dispatchEvent(new KeyboardEvent("keyup", { key: "q", bubbles: true }));
  return listener;
}

describe("Hotkeys user setting", () => {
  afterEach(() => $(document).off("keydown.hotkeys keyup.hotkeys"));

  it("is off for logged-out users by default", async () => {
    setSiteData("site-user", { is: { anonymous: true }, settings: { hotkeys: false } });
    expect(await pressSearch()).not.toHaveBeenCalled();
  });

  it("follows the browser setting for logged-out users", async () => {
    localStorage.setItem("e6.hotkeys", "true");
    setSiteData("site-user", { is: { anonymous: true }, settings: { hotkeys: false } });
    expect(await pressSearch()).toHaveBeenCalledOnce();
  });

  it("follows the account setting for logged-in users, ignoring the browser setting", async () => {
    localStorage.setItem("e6.hotkeys", "true");
    setSiteData("site-user", { is: { member: true }, settings: { hotkeys: false } });
    expect(await pressSearch()).not.toHaveBeenCalled();
  });

  it("fires for logged-in users who enabled shortcuts", async () => {
    setSiteData("site-user", { is: { member: true }, settings: { hotkeys: true } });
    expect(await pressSearch()).toHaveBeenCalledOnce();
  });
});
