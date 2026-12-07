/**
 * Topic pages only list the posts the viewer can see, so a post's page differs between users.
 * Old `?page=N#forum_post_X` links can therefore land on a page without the post: send those
 * to `/forum_topics/:id/posts/:post_id`, which renders the viewer's page containing it.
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

  private resolve (): void {
    const match = /^#forum_post_(\d+)$/.exec(window.location.hash);
    if (!match || !this.topicId) return;

    const postId = match[1];
    if (document.getElementById(`forum_post_${postId}`)) return;

    // Already resolved by the server; the post is hidden from this viewer.
    const resolved = /^\/forum_topics\/\d+\/posts\/(\d+)\/?$/.exec(window.location.pathname);
    if (resolved && resolved[1] === postId) return;

    window.location.replace(`/forum_topics/${this.topicId}/posts/${postId}#forum_post_${postId}`);
  }
}
