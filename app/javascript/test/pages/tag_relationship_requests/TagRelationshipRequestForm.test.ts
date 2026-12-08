import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { jsonResponse } from "../../helpers";
import type { CheckResult } from "@/pages/tag_relationship_requests/TagRelationshipRequestForm";

// Mirrors tag_relationship_requests/_form.html.erb
function mount (kind: "alias" | "implication", antecedent = "", consequent = ""): void {
  document.body.insertAdjacentHTML("beforeend", `
    <form class="tag-request-form" data-check-url="/tag_${kind}_request/check.json" data-kind="${kind}">
      <div class="tag-request-tags">
        <input name="tag_${kind}_request[antecedent_name]" value="${antecedent}">
        <button type="button" class="tag-request-swap" hidden>Swap tags</button>
        <input name="tag_${kind}_request[consequent_name]" value="${consequent}">
      </div>
      <div class="tag-request-preview" hidden></div>
      <input type="submit" value="Submit request">
    </form>`);
}

function result (overrides: Partial<CheckResult> = {}): CheckResult {
  return {
    antecedent_name: "kitty",
    consequent_name: "domestic_cat",
    antecedent: { name: "kitty", exists: true, post_count: 1, category: 0, category_name: "general" },
    consequent: { name: "domestic_cat", exists: true, post_count: 1200, category: 5, category_name: "species" },
    errors: [],
    warnings: [],
    related: [],
    ...overrides,
  };
}

const $ = <T extends Element = HTMLElement>(selector: string) => document.querySelector<T>(selector)!;
const antecedentInput = () => $<HTMLInputElement>("input[name$='[antecedent_name]']");
const consequentInput = () => $<HTMLInputElement>("input[name$='[consequent_name]']");
const submitButton = () => $<HTMLInputElement>("[type=submit]");

// tick() uses setTimeout, which is faked here
const flush = () => vi.advanceTimersByTimeAsync(0);

async function boot (): Promise<void> {
  const { default: TagRelationshipRequestForm } = await import("@/pages/tag_relationship_requests/TagRelationshipRequestForm");
  void TagRelationshipRequestForm.instance;
  await flush();
}

function type (input: HTMLInputElement, value: string): void {
  input.value = value;
  input.dispatchEvent(new Event("input", { bubbles: true }));
}

describe("TagRelationshipRequestForm", () => {
  let fetchMock: ReturnType<typeof vi.fn>;

  beforeEach(() => {
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
    fetchMock = vi.fn().mockResolvedValue(jsonResponse(result()));
    vi.stubGlobal("fetch", fetchMock);
  });

  afterEach(() => {
    vi.useRealTimers();
    document.querySelector("form.tag-request-form")?.remove();
  });

  it("does nothing without the form", async () => {
    await boot();
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("stays quiet until both tags are filled in", async () => {
    mount("alias", "kitty");
    await boot();

    expect(fetchMock).not.toHaveBeenCalled();
    expect($(".tag-request-preview").hidden).toBe(true);
  });

  it("shows the swap button and a plain-language alias summary", async () => {
    mount("alias");
    await boot();
    expect($(".tag-request-swap").hidden).toBe(false);

    type(antecedentInput(), "kitty");
    type(consequentInput(), "Domestic Cat");

    const preview = $(".tag-request-preview");
    expect(preview.hidden).toBe(false);
    expect(preview.textContent).toContain("Posts tagged kitty will be retagged domestic_cat.");
  });

  it("describes implications as 'every X is a Y'", async () => {
    mount("implication", "domestic_cat", "felid");
    await boot();
    expect($(".tag-request-preview").textContent).toContain("Read it as “every domestic_cat is a felid”");
  });

  it("debounces the check and sends both names", async () => {
    mount("alias");
    await boot();

    type(antecedentInput(), "kit");
    type(antecedentInput(), "kitty");
    type(consequentInput(), "domestic_cat");
    expect(fetchMock).not.toHaveBeenCalled();

    await vi.advanceTimersByTimeAsync(400);
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(fetchMock.mock.calls[0][0]).toBe("/tag_alias_request/check.json?antecedent_name=kitty&consequent_name=domestic_cat");
  });

  it("renders tag info next to each input", async () => {
    mount("alias", "kitty", "domestic_cat");
    await boot();

    const infos = document.querySelectorAll(".tag-request-tag-info");
    expect(infos[0].textContent).toBe("1 post · general");
    expect(infos[1].textContent).toBe("1,200 posts · species");
    expect(infos[1].querySelector("a")!.className).toBe("tag-type-5");
  });

  it("disables submit while there are blocking errors", async () => {
    fetchMock.mockResolvedValueOnce(jsonResponse(result({ errors: ["Pick two different tags"] })));
    mount("alias", "kitty", "domestic_cat");
    await boot();

    expect(submitButton().disabled).toBe(true);
    expect($(".tag-request-error").textContent).toBe("Pick two different tags");

    type(consequentInput(), "cat");
    await vi.advanceTimersByTimeAsync(400);
    expect(submitButton().disabled).toBe(false);
  });

  it("leaves submit enabled when the check fails", async () => {
    fetchMock.mockRejectedValueOnce(new TypeError("offline"));
    mount("alias", "kitty", "domestic_cat");
    await boot();

    expect(submitButton().disabled).toBe(false);
  });

  it("applies a warning's suggested action", async () => {
    fetchMock.mockResolvedValueOnce(jsonResponse(result({
      warnings: [{ message: "Did you mean the other way around?", action: { label: "Swap the tags", antecedent_name: "domestic_cat", consequent_name: "kitty" } }],
    })));
    mount("alias", "kitty", "domestic_cat");
    await boot();

    $<HTMLButtonElement>(".tag-request-action").click();
    expect(antecedentInput().value).toBe("domestic_cat");
    expect(consequentInput().value).toBe("kitty");
    expect(fetchMock).toHaveBeenCalledTimes(2);
  });

  it("swaps the tags with the swap button", async () => {
    mount("implication", "felid", "domestic_cat");
    await boot();

    $<HTMLButtonElement>(".tag-request-swap").click();
    expect(antecedentInput().value).toBe("domestic_cat");
    expect(consequentInput().value).toBe("felid");
  });

  it("lists related requests as links", async () => {
    fetchMock.mockResolvedValueOnce(jsonResponse(result({
      related: [{ type: "alias", id: 7, status: "pending", label: "Alias #7: kitty → cat", url: "/tag_aliases/7", note: "Blocks this request" }],
    })));
    mount("alias", "kitty", "domestic_cat");
    await boot();

    const link = $<HTMLAnchorElement>(".tag-request-related a");
    expect(link.getAttribute("href")).toBe("/tag_aliases/7");
    expect(link.parentElement!.textContent).toBe("Alias #7: kitty → cat (pending) – Blocks this request");
  });

  it("ignores a stale response that resolves after a newer one", async () => {
    let resolveFirst: (value: unknown) => void = () => {};
    fetchMock
      .mockImplementationOnce(() => new Promise((resolve) => { resolveFirst = resolve; }))
      .mockResolvedValueOnce(jsonResponse(result({ errors: [] })));
    mount("alias", "kitty", "domestic_cat");
    await boot();

    type(consequentInput(), "cat");
    await vi.advanceTimersByTimeAsync(400);
    resolveFirst(jsonResponse(result({ errors: ["stale"] })));
    await flush();

    expect(document.querySelector(".tag-request-error")).toBeNull();
  });
});
