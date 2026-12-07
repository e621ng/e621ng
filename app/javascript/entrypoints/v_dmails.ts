// dmails

import ModuleRegistry from "@/utility/ModuleRegistry";
import State from "@/utility/StateUtils";

import DMailBulkDelete from "@/pages/dmails/BulkDelete";
import "@/pages/dmails/copy_links_to_clipboard";
import "@/pages/forum_topics/mark_as_read";

State.onReady(() => {
  void DMailBulkDelete.instance;

  ModuleRegistry.register("v_dmails", { DMailBulkDelete: DMailBulkDelete.instance });
});
