import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

let originalLocation: Location;
let locationReplace: ReturnType<typeof vi.fn>;

function setLocation (url: string): void {
  const fakeLocation: any = new URL(url);
  fakeLocation.replace = locationReplace;
  Object.defineProperty(window, "location", { configurable: true, writable: true, value: fakeLocation });
}

// Mirrors forum_topics/show.html.erb
function mount (postIds: number[]): void {
  document.body.innerHTML = `
    <div id="c-forum-topics">
      <div id="a-show" data-topic-id="12">
        <div class="list-of-forum-posts">
          ${postIds.map((id) => `<article id="forum_post_${id}"></article>`).join("")}
        </div>
      </div>
    </div>`;
}

async function boot (): Promise<void> {
  const ForumPostAnchor = (await import("@/pages/forum_topics/ForumPostAnchor")).default;
  void ForumPostAnchor.instance;
}

describe("ForumPostAnchor", () => {
  beforeEach(() => {
    vi.resetModules();
    originalLocation = window.location;
    locationReplace = vi.fn();
    sessionStorage.clear();
  });

  afterEach(() => {
    Object.defineProperty(window, "location", { configurable: true, writable: true, value: originalLocation });
    document.body.innerHTML = "";
  });

  it("redirects to the post route when the anchored post is not on the page", async () => {
    mount([1, 2]);
    setLocation("http://localhost/forum_topics/12?page=7#forum_post_99");
    await boot();
    expect(locationReplace).toHaveBeenCalledWith("/forum_topics/12/posts/99");
  });

  it("does nothing when the anchored post is on the page", async () => {
    mount([1, 99]);
    setLocation("http://localhost/forum_topics/12?page=7#forum_post_99");
    await boot();
    expect(locationReplace).not.toHaveBeenCalled();
  });

  it("does nothing without a forum post anchor", async () => {
    mount([1]);
    setLocation("http://localhost/forum_topics/12?page=2#top");
    await boot();
    expect(locationReplace).not.toHaveBeenCalled();
  });

  it("does not redirect again after the server placed us on the post's page", async () => {
    mount([1]);
    setLocation("http://localhost/forum_topics/12?page=7#forum_post_99");
    await boot();
    expect(locationReplace).toHaveBeenCalledTimes(1);

    // The redirect lands on a page without the post: it is hidden from this viewer
    vi.resetModules();
    setLocation("http://localhost/forum_topics/12?page=6#forum_post_99");
    await boot();
    expect(locationReplace).toHaveBeenCalledTimes(1);
  });

  it("forgets the attempt once the post is found", async () => {
    mount([1]);
    setLocation("http://localhost/forum_topics/12?page=7#forum_post_99");
    await boot();

    vi.resetModules();
    mount([1, 99]);
    setLocation("http://localhost/forum_topics/12?page=6#forum_post_99");
    await boot();
    expect(sessionStorage.length).toBe(0);
  });

  it("does not redirect without session storage", async () => {
    // Browsers that block storage throw on access
    const original = Object.getOwnPropertyDescriptor(window, "sessionStorage")!;
    Object.defineProperty(window, "sessionStorage", {
      configurable: true,
      get: () => {
        throw new DOMException("blocked", "SecurityError");
      },
    });
    try {
      mount([1]);
      setLocation("http://localhost/forum_topics/12?page=7#forum_post_99");
      await boot();
      expect(locationReplace).not.toHaveBeenCalled();
    } finally {
      Object.defineProperty(window, "sessionStorage", original);
    }
  });

  it("does nothing outside a topic page", async () => {
    document.body.innerHTML = "<div id=\"c-forum-posts\"></div>";
    setLocation("http://localhost/forum_posts/5#forum_post_99");
    await boot();
    expect(locationReplace).not.toHaveBeenCalled();
  });

  it("reacts to hash changes", async () => {
    mount([1]);
    setLocation("http://localhost/forum_topics/12");
    await boot();
    expect(locationReplace).not.toHaveBeenCalled();

    window.location.hash = "#forum_post_42";
    window.dispatchEvent(new HashChangeEvent("hashchange"));
    expect(locationReplace).toHaveBeenCalledWith("/forum_topics/12/posts/42");
  });
});
