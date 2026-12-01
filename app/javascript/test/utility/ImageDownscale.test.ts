import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { setSiteData } from "../helpers";
import { downscaleImage, resetCanvasProbe } from "@/utility/ImageDownscale";

// Seed before the first Settings access (the singleton caches on first read).
setSiteData("site-settings", { Posts: { default_bg_color: "152f56" } });

// jsdom implements neither createImageBitmap nor canvas; both are stubbed.
// What matters here is the contract: a JPEG blob on success, the ORIGINAL
// file on any failure.

const file = new File([new ArrayBuffer(64)], "big.png", { type: "image/png" });
const jpeg = new Blob(["jpeg"], { type: "image/jpeg" });

const bitmap = { width: 1000, height: 500, close: vi.fn() };

// What an honest canvas returns for the readability probe's colors.
const probePixels = [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 17, 34, 51, 255];
const imageData = (pixels: number[]) => vi.fn().mockReturnValue({ data: new Uint8ClampedArray(pixels) });

let ctx: {
  drawImage: ReturnType<typeof vi.fn>,
  fillRect: ReturnType<typeof vi.fn>,
  getImageData: ReturnType<typeof vi.fn>,
  fillStyle: string,
};

beforeEach(() => {
  resetCanvasProbe();
  (globalThis as any).createImageBitmap = vi.fn().mockResolvedValue(bitmap);
  ctx = { drawImage: vi.fn(), fillRect: vi.fn(), getImageData: imageData(probePixels), fillStyle: "" };
  HTMLCanvasElement.prototype.getContext = vi.fn().mockReturnValue(ctx) as any;
  HTMLCanvasElement.prototype.toBlob = function (cb) { cb(jpeg); };
});
afterEach(() => {
  delete (globalThis as any).createImageBitmap;
  vi.restoreAllMocks();
});

describe("utility/ImageDownscale", () => {
  it("returns the encoded blob and closes the bitmap", async () => {
    expect(await downscaleImage(file)).toBe(jpeg);
    expect(bitmap.close).toHaveBeenCalled();
  });

  it("flattens transparency onto the site background before drawing", async () => {
    await downscaleImage(file, 300);
    // Matches the flatten the indexed previews got (Settings.Posts.default_bg_color).
    expect(ctx.fillStyle).toBe("#152f56");
    expect(ctx.fillRect).toHaveBeenCalledWith(0, 0, 300, 150);
    // Background first, image on top.
    expect(ctx.fillRect.mock.invocationCallOrder.at(-1)).toBeLessThan(ctx.drawImage.mock.invocationCallOrder[0]);
  });

  // Captures the canvas the helper creates, to assert its dimensions.
  function trackCanvas (): HTMLCanvasElement[] {
    const created: HTMLCanvasElement[] = [];
    const origCreate = document.createElement.bind(document);
    vi.spyOn(document, "createElement").mockImplementation((tag: string) => {
      const el = origCreate(tag);
      if (tag === "canvas") created.push(el as HTMLCanvasElement);
      return el;
    });
    return created;
  }

  it("scales the longer edge down to maxDim", async () => {
    const created = trackCanvas();
    await downscaleImage(file, 300);
    expect(created.at(-1)!.width).toBe(300);
    expect(created.at(-1)!.height).toBe(150);
  });

  it("never upscales a small image", async () => {
    (globalThis as any).createImageBitmap = vi.fn().mockResolvedValue({ width: 100, height: 50, close: vi.fn() });
    const created = trackCanvas();
    await downscaleImage(file, 300);
    expect(created.at(-1)!.width).toBe(100);
    expect(created.at(-1)!.height).toBe(50);
  });

  it("falls back to the original when the canvas has no 2d context", async () => {
    HTMLCanvasElement.prototype.getContext = vi.fn().mockReturnValue(null) as any;
    expect(await downscaleImage(file)).toBe(file);
  });

  it("falls back to the original when encoding yields no blob", async () => {
    HTMLCanvasElement.prototype.toBlob = function (cb) { cb(null); };
    expect(await downscaleImage(file)).toBe(file);
  });

  it("falls back to the original when decoding fails entirely", async () => {
    (globalThis as any).createImageBitmap = vi.fn().mockRejectedValue(new Error("bad image"));
    // The <img> fallback also fails at object-URL creation.
    vi.spyOn(URL, "createObjectURL").mockImplementation(() => { throw new Error("no blobs"); });
    expect(await downscaleImage(file)).toBe(file);
  });

  describe("blocked canvas reads", () => {
    it("sends the original when reads come back blank", async () => {
      ctx.getImageData = imageData(new Array(16).fill(255));
      expect(await downscaleImage(file)).toBe(file);
      expect(ctx.drawImage).not.toHaveBeenCalled();
    });

    it("sends the original when reads come back transparent", async () => {
      ctx.getImageData = imageData(new Array(16).fill(0));
      expect(await downscaleImage(file)).toBe(file);
    });

    it("sends the original when reading throws", async () => {
      ctx.getImageData = vi.fn().mockImplementation(() => { throw new DOMException("blocked", "SecurityError"); });
      expect(await downscaleImage(file)).toBe(file);
    });

    it("still downscales when reads carry only slight noise", async () => {
      ctx.getImageData = imageData(probePixels.map((v, i) => (i % 4 === 3 ? v : Math.min(255, Math.max(0, v + (i % 2 ? 3 : -3))))));
      expect(await downscaleImage(file)).toBe(jpeg);
    });

    it("probes only once per page", async () => {
      await downscaleImage(file);
      await downscaleImage(file);
      expect(ctx.getImageData).toHaveBeenCalledTimes(1);
    });
  });
});
