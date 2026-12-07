// forum_topics

import ModuleRegistry from "@/utility/ModuleRegistry";
import State from "@/utility/StateUtils";

import "@/pages/forum_posts/ForumPostVote";
import ForumPostAnchor from "@/pages/forum_topics/ForumPostAnchor";

State.onReady(() => {
  void ForumPostAnchor.instance;

  ModuleRegistry.register("v_forum-topics_show");
});
