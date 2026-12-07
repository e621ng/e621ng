import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

// Mirrors the form in dmails/index.html.erb
function mount (ids: number[]): void {
  const rows = ids.map((id) => `
    <tr><td><input type="checkbox" name="ids[]" value="${id}" class="dmail-select"></td></tr>`).join("");
  document.body.innerHTML = `
    <div id="c-dmails">
      <form id="dmail-bulk-form" action="/dmails/bulk_delete" method="post">
        <table>
          <thead><tr><th><input type="checkbox" id="dmail-select-all"></th></tr></thead>
          <tbody>${rows}</tbody>
        </table>
        <input type="submit" id="dmail-bulk-delete" value="Delete selected">
      </form>
    </div>`;
}

async function boot () {
  const DMailBulkDelete = (await import("@/pages/dmails/BulkDelete")).default;
  return DMailBulkDelete.instance;
}

const button = () => document.querySelector<HTMLInputElement>("#dmail-bulk-delete")!;
const selectAll = () => document.querySelector<HTMLInputElement>("#dmail-select-all")!;
const rowBox = (id: number) => document.querySelector<HTMLInputElement>(`input.dmail-select[value="${id}"]`)!;

function toggle (box: HTMLInputElement): void {
  box.checked = !box.checked;
  box.dispatchEvent(new Event("change", { bubbles: true }));
}

function submit (): Event {
  const event = new Event("submit", { bubbles: true, cancelable: true });
  document.querySelector("form")!.dispatchEvent(event);
  return event;
}

describe("DMailBulkDelete", () => {
  let confirmSpy: ReturnType<typeof vi.fn>;

  beforeEach(() => {
    confirmSpy = vi.fn(() => true);
    vi.stubGlobal("confirm", confirmSpy);
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("does nothing without the form", async () => {
    document.body.innerHTML = "<div></div>";
    await expect(boot()).resolves.toBeDefined();
  });

  it("starts with the button disabled", async () => {
    mount([1, 2]);
    await boot();
    expect(button().disabled).toBe(true);
    expect(button().value).toBe("Delete selected");
  });

  it("enables the button and shows the count when rows are selected", async () => {
    mount([1, 2, 3]);
    await boot();
    toggle(rowBox(1));
    toggle(rowBox(3));
    expect(button().disabled).toBe(false);
    expect(button().value).toBe("Delete selected (2)");
    expect(selectAll().checked).toBe(false);
    expect(selectAll().indeterminate).toBe(true);
  });

  it("selects and clears every row from the header checkbox", async () => {
    mount([1, 2]);
    await boot();
    toggle(selectAll());
    expect(rowBox(1).checked).toBe(true);
    expect(rowBox(2).checked).toBe(true);
    expect(button().value).toBe("Delete selected (2)");

    toggle(selectAll());
    expect(rowBox(1).checked).toBe(false);
    expect(button().disabled).toBe(true);
  });

  it("checks the header box once every row is selected by hand", async () => {
    mount([1, 2]);
    await boot();
    toggle(rowBox(1));
    toggle(rowBox(2));
    expect(selectAll().checked).toBe(true);
    expect(selectAll().indeterminate).toBe(false);
  });

  it("asks for confirmation with the count before submitting", async () => {
    mount([1, 2]);
    await boot();
    toggle(rowBox(2));
    const event = submit();
    expect(confirmSpy).toHaveBeenCalledWith("Are you sure you want to delete 1 message?");
    expect(event.defaultPrevented).toBe(false);
  });

  it("cancels the submit when the confirmation is declined", async () => {
    confirmSpy.mockReturnValue(false);
    mount([1, 2]);
    await boot();
    toggle(selectAll());
    const event = submit();
    expect(confirmSpy).toHaveBeenCalledWith("Are you sure you want to delete 2 messages?");
    expect(event.defaultPrevented).toBe(true);
  });

  it("blocks an empty submit without asking", async () => {
    mount([1]);
    await boot();
    const event = submit();
    expect(confirmSpy).not.toHaveBeenCalled();
    expect(event.defaultPrevented).toBe(true);
  });
});
