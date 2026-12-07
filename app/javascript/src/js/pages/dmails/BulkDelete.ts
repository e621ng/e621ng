/** Row checkboxes and the "Delete selected" button on dmails#index */
export default class DMailBulkDelete {

  /* ============================== */
  /* ===== Singleton pattern ====== */
  /* ============================== */

  private static _instance: DMailBulkDelete | null = null;
  public static get instance (): DMailBulkDelete {
    if (!DMailBulkDelete._instance)
      DMailBulkDelete._instance = new DMailBulkDelete();
    return DMailBulkDelete._instance;
  }


  /* ============================== */
  /* ======= Initialization ======= */
  /* ============================== */

  private readonly form: HTMLFormElement | null;
  private readonly selectAll: HTMLInputElement | null;
  private readonly button: HTMLInputElement | null;

  private constructor () {
    if (DMailBulkDelete._instance)
      throw new Error("DMailBulkDelete is a singleton class. Use DMailBulkDelete.instance to access the instance.");

    this.form = document.querySelector<HTMLFormElement>("form#dmail-bulk-form");
    this.selectAll = this.form?.querySelector<HTMLInputElement>("#dmail-select-all") ?? null;
    this.button = this.form?.querySelector<HTMLInputElement>("#dmail-bulk-delete") ?? null;
    if (!this.form) return;

    this.form.addEventListener("change", (event) => {
      const target = event.target as HTMLInputElement;
      if (target === this.selectAll) {
        for (const box of this.checkboxes) box.checked = target.checked;
      }
      this.refresh();
    });

    this.form.addEventListener("submit", (event) => {
      const count = this.selected.length;
      const noun = count === 1 ? "message" : "messages";
      if (count > 0 && confirm(`Are you sure you want to delete ${count} ${noun}?`)) return;

      // Also keeps rails-ujs (delegated on document) from disabling the button
      event.preventDefault();
      event.stopPropagation();
    });

    this.refresh();
  }


  /* ============================== */
  /* ============ State =========== */
  /* ============================== */

  private get checkboxes (): HTMLInputElement[] {
    return Array.from(this.form?.querySelectorAll<HTMLInputElement>("input.dmail-select") ?? []);
  }

  private get selected (): HTMLInputElement[] {
    return this.checkboxes.filter((box) => box.checked);
  }

  /** Syncs the button label / disabled state and the "select all" box with the row checkboxes */
  private refresh (): void {
    const total = this.checkboxes.length;
    const count = this.selected.length;

    if (this.selectAll) {
      this.selectAll.checked = total > 0 && count === total;
      this.selectAll.indeterminate = count > 0 && count < total;
    }

    if (this.button) {
      this.button.disabled = count === 0;
      this.button.value = count > 0 ? `Delete selected (${count})` : "Delete selected";
    }
  }
}
