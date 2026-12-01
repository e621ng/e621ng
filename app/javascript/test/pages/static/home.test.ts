import { beforeEach, describe, expect, it, vi } from "vitest";

const analytics = vi.hoisted(() => ({
  events: { search_trend: true },
  track: vi.fn(),
}));

vi.mock("@/core/Analytics", () => ({
  default: {
    get Events () {
      return analytics.events;
    },
    track: analytics.track,
  },
}));

function render () {
  const link = (tag: string) => `<a href="/posts?tags=${tag}&ref=rising" data-tag="${tag}" data-category="0">${tag}</a>`;
  document.body.innerHTML = `
    <section id="home-trends" class="hidden">
      <h3 aria-controls="home-trends" aria-expanded="false">Trending</h3>
      <div class="rising-list">${link("tag_a")}${link("tag_b")}${link("tag_c")}</div>
    </section>`;
}

function clickLink (tag: string, type = "click", button = 0) {
  const event = new MouseEvent(type, { bubbles: true, cancelable: true, button });
  event.preventDefault();
  document.querySelector(`a[data-tag="${tag}"]`)!.dispatchEvent(event);
}

describe("Home trend analytics", () => {
  beforeEach(async () => {
    analytics.events.search_trend = true;
    analytics.track.mockClear();
    render();
    // Importing the module bootstraps it against the current document
    vi.resetModules();
    await import("@/pages/static/home/Home");
  });

  it("tracks each distinct tag once, including middle-clicks", () => {
    clickLink("tag_a");
    clickLink("tag_a");
    clickLink("tag_b", "auxclick", 1);
    clickLink("tag_c", "auxclick", 2); // Right-click is ignored

    expect(analytics.track).toHaveBeenCalledTimes(2);
    expect(analytics.track).toHaveBeenNthCalledWith(1, "search_trend", { tag: "tag_a", category: "0" });
    expect(analytics.track).toHaveBeenNthCalledWith(2, "search_trend", { tag: "tag_b", category: "0" });
  });
});
