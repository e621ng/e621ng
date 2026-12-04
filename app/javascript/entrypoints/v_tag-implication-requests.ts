// tag_implication_requests

import ModuleRegistry from "@/utility/ModuleRegistry";
import State from "@/utility/StateUtils";

import TagRelationshipRequestForm from "@/pages/tag_relationship_requests/TagRelationshipRequestForm";

State.onReady(() => {
  void TagRelationshipRequestForm.instance;

  ModuleRegistry.register("v_tag-implication-requests", { TagRelationshipRequestForm: TagRelationshipRequestForm.instance });
});
