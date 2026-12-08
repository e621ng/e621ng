import HTTP from "@/utility/HTTP";
import TimingUtils from "@/utility/TimingUtils";

/** Mirrors TagRelationshipRequestCheck#as_json */
export interface CheckTag {
  name: string;
  exists: boolean;
  post_count: number;
  category: number | null;
  category_name: string | null;
}

export interface CheckAction {
  label: string;
  antecedent_name: string;
  consequent_name: string;
}

export interface CheckRelated {
  type: string;
  id: number;
  status: string;
  label: string;
  url: string;
  note: string;
}

export interface CheckResult {
  antecedent_name: string;
  consequent_name: string;
  antecedent: CheckTag | null;
  consequent: CheckTag | null;
  errors: string[];
  warnings: { message: string; action?: CheckAction }[];
  related: CheckRelated[];
}

const CHECK_DELAY = 400;

/** Live feedback on the tag alias / implication request forms. */
export default class TagRelationshipRequestForm {

  /* ============================== */
  /* ===== Singleton pattern ====== */
  /* ============================== */

  private static _instance: TagRelationshipRequestForm | null = null;
  public static get instance (): TagRelationshipRequestForm {
    if (!TagRelationshipRequestForm._instance)
      TagRelationshipRequestForm._instance = new TagRelationshipRequestForm();
    return TagRelationshipRequestForm._instance;
  }


  /* ============================== */
  /* ======= Initialization ======= */
  /* ============================== */

  private form: HTMLFormElement;
  private antecedent: HTMLInputElement;
  private consequent: HTMLInputElement;
  private preview: HTMLElement;
  private submit: HTMLInputElement | HTMLButtonElement | null;
  private checkUrl: string;
  private kind: "alias" | "implication";

  private requestId = 0;
  private controller: AbortController | null = null;
  private tagInfo = new WeakMap<HTMLInputElement, HTMLElement>();

  private constructor () {
    if (TagRelationshipRequestForm._instance)
      throw new Error("TagRelationshipRequestForm is a singleton class. Use TagRelationshipRequestForm.instance to access the instance.");

    const form = document.querySelector<HTMLFormElement>("form.tag-request-form");
    const antecedent = form?.querySelector<HTMLInputElement>("input[name$='[antecedent_name]']");
    const consequent = form?.querySelector<HTMLInputElement>("input[name$='[consequent_name]']");
    const preview = form?.querySelector<HTMLElement>(".tag-request-preview");
    if (!form || !antecedent || !consequent || !preview) return;

    this.form = form;
    this.antecedent = antecedent;
    this.consequent = consequent;
    this.preview = preview;
    this.submit = form.querySelector<HTMLInputElement | HTMLButtonElement>("[type=submit]");
    this.checkUrl = form.dataset.checkUrl ?? "";
    this.kind = form.dataset.kind === "implication" ? "implication" : "alias";

    for (const input of [antecedent, consequent]) {
      const info = document.createElement("div");
      info.className = "tag-request-tag-info";
      input.insertAdjacentElement("afterend", info);
      this.tagInfo.set(input, info);
    }

    const swap = form.querySelector<HTMLButtonElement>(".tag-request-swap");
    if (swap) {
      swap.hidden = false;
      swap.addEventListener("click", () => this.fill(this.consequent.value, this.antecedent.value));
    }

    const debounced = TimingUtils.debounce(() => void this.check(), CHECK_DELAY);
    form.addEventListener("input", (event) => {
      if (event.target === antecedent || event.target === consequent) {
        this.renderSummary();
        debounced();
      }
    });

    this.renderSummary();
    void this.check();
  }


  /* ============================== */
  /* =========== Checks =========== */
  /* ============================== */

  public async check (): Promise<void> {
    const antecedent = this.antecedent.value.trim();
    const consequent = this.consequent.value.trim();

    this.controller?.abort();
    const id = ++this.requestId;

    if (!antecedent || !consequent) {
      this.renderResult(null);
      return;
    }

    this.controller = new AbortController();
    let result: CheckResult | null = null;
    try {
      const params = { antecedent_name: antecedent, consequent_name: consequent };
      const response = await HTTP.get(this.checkUrl, params, this.controller.signal);
      if (response.ok) result = await response.json();
    } catch {
      // Aborted or offline: fall back to server-side validation on submit
    }

    if (id !== this.requestId) return; // A newer check is in flight
    this.renderResult(result);
  }

  private fill (antecedent: string, consequent: string): void {
    this.antecedent.value = antecedent;
    this.consequent.value = consequent;
    this.renderSummary();
    void this.check();
  }


  /* ============================== */
  /* ========= Rendering ========== */
  /* ============================== */

  /** Plain-language description of what the request does, updated as the user types */
  private renderSummary (): void {
    const antecedent = normalize(this.antecedent.value);
    const consequent = normalize(this.consequent.value);
    const ready = Boolean(antecedent && consequent);

    this.preview.hidden = !ready;
    this.preview.replaceChildren();
    if (!ready) return;

    const summary = el("p", "tag-request-summary");
    if (this.kind === "alias") {
      summary.append("Posts tagged ", tagName(antecedent), " will be retagged ", tagName(consequent), ". Anyone adding ", tagName(antecedent), " in the future will get ", tagName(consequent), " instead.");
    } else {
      summary.append("Every post tagged ", tagName(antecedent), " will also be tagged ", tagName(consequent), ".");
      const hint = el("p", "tag-request-summary-hint");
      hint.append("Read it as “every ", tagName(antecedent), " is a ", tagName(consequent), "”. If that sounds wrong, swap the tags.");
      this.preview.append(summary, hint);
      return;
    }
    this.preview.append(summary);
  }

  private renderResult (result: CheckResult | null): void {
    this.renderSummary();
    this.renderTagInfo(this.antecedent, result?.antecedent ?? null);
    this.renderTagInfo(this.consequent, result?.consequent ?? null);
    if (this.submit) this.submit.disabled = Boolean(result?.errors.length);
    this.form.classList.toggle("tag-request-invalid", Boolean(result?.errors.length));
    if (!result) return;

    const messages = el("ul", "tag-request-messages");
    for (const error of result.errors)
      messages.append(el("li", "tag-request-error", error));
    for (const warning of result.warnings) {
      const item = el("li", "tag-request-warning", warning.message);
      if (warning.action) {
        const { label, antecedent_name, consequent_name } = warning.action;
        const button = el("button", "st-button tag-request-action", label);
        button.type = "button";
        button.addEventListener("click", () => this.fill(antecedent_name, consequent_name));
        item.append(" ", button);
      }
      messages.append(item);
    }
    if (messages.childElementCount) this.preview.append(messages);

    if (result.related.length) {
      const section = el("div", "tag-request-related");
      section.append(el("h4", null, "Related requests"));
      const list = el("ul");
      for (const related of result.related) {
        const link = el("a", null, related.label);
        link.href = related.url;
        link.target = "_blank";
        list.append(el("li", null, link, ` (${related.status}) – ${related.note}`));
      }
      section.append(list);
      this.preview.append(section);
    }
  }

  private renderTagInfo (input: HTMLInputElement, tag: CheckTag | null): void {
    const info = this.tagInfo.get(input);
    if (!info) return;
    info.replaceChildren();
    if (!tag) return;

    if (tag.post_count === 0) {
      info.append(el("span", "tag-request-tag-empty", tag.exists ? "No posts" : "New tag – no posts yet"));
      return;
    }

    const link = el("a", tag.category === null ? null : `tag-type-${tag.category}`, `${tag.post_count.toLocaleString()} ${tag.post_count === 1 ? "post" : "posts"}`);
    link.href = `/posts?tags=${encodeURIComponent(tag.name)}`;
    link.target = "_blank";
    info.append(link);
    if (tag.category_name) info.append(` · ${tag.category_name}`);
  }
}

function normalize (name: string): string {
  return name.trim().toLowerCase().replace(/ /g, "_");
}

function tagName (name: string): HTMLElement {
  return el("strong", "tag-request-name", name);
}

function el<K extends keyof HTMLElementTagNameMap> (tag: K, className?: string | null, ...children: (string | Node)[]): HTMLElementTagNameMap[K] {
  const node = document.createElement(tag);
  if (className) node.className = className;
  node.append(...children);
  return node;
}
