/**
 * Topic pages only list the posts the viewer can see, so a post's page differs between users.
 * A shared `?page=N#forum_post_X` link can therefore land on a page without the post: send those
 * through `/forum_topics/:id/posts/:post_id`, which redirects to the viewer's page containing it.
 */
export default class ForumPostAnchor {

  /* ============================== */
  /* ===== Singleton pattern ====== */
  /* ============================== */

  private static _instance: ForumPostAnchor | null = null;
  public static get instance (): ForumPostAnchor {
    if (!ForumPostAnchor._instance)
      ForumPostAnchor._instance = new ForumPostAnchor();
    return ForumPostAnchor._instance;
  }


  /* ============================== */
  /* ======= Initialization ======= */
  /* ============================== */

  private readonly topicId: string | null = null;

  private constructor () {
    if (ForumPostAnchor._instance)
      throw new Error("ForumPostAnchor is a singleton class. Use ForumPostAnchor.instance to access the instance.");

    const container = document.querySelector<HTMLElement>("#c-forum-topics #a-show[data-topic-id]");
    if (!container) return;
    this.topicId = container.dataset.topicId ?? null;

    window.addEventListener("hashchange", () => this.resolve());
    this.resolve();
  }


  /* ============================== */
  /* ========== Behavior ========== */
  /* ============================== */

  private static readonly ATTEMPT_KEY = "e6.forum_post_anchor";

  private resolve (): void {
    const match = /^#forum_post_(\d+)$/.exec(window.location.hash);
    if (!match || !this.topicId) return;

    const postId = match[1];
    if (document.getElementById(`forum_post_${postId}`)) {
      ForumPostAnchor.takeAttempt();
      return;
    }

    // The server already placed us on the post's page, so it is hidden from this viewer.
    if (ForumPostAnchor.takeAttempt() === postId) return;
    if (!ForumPostAnchor.recordAttempt(postId)) return;

    window.location.replace(`/forum_topics/${this.topicId}/posts/${postId}`);
  }

  /** Returns and clears the post id of the last redirect. */
  private static takeAttempt (): string | null {
    try {
      const value = sessionStorage.getItem(ForumPostAnchor.ATTEMPT_KEY);
      sessionStorage.removeItem(ForumPostAnchor.ATTEMPT_KEY);
      return value;
    } catch {
      return null;
    }
  }

  /** Without storage there is no loop guard, so don't redirect at all. */
  private static recordAttempt (postId: string): boolean {
    try {
      sessionStorage.setItem(ForumPostAnchor.ATTEMPT_KEY, postId);
      return true;
    } catch {
      return false;
    }
  }
}
