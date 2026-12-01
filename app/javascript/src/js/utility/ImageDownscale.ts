/**
 * Downscale an image File to a small JPEG for the IQDB similarity check.
 * IQDB only uses a ~128px thumbnail, so shipping the original multi-MB file
 * (which gets uploaded again on submit) is pure waste.
 *
 * Resolves to the original File on any failure (decode, canvas, toBlob) —
 * the server thumbnails whatever it receives, so the caller never needs a
 * try/catch.
 */

import Settings from "@/utility/Settings";

export async function downscaleImage (file: File, maxDim = 300): Promise<Blob> {
  try {
    if (!canvasReadable()) return file;
    const source = await decode(file);
    const scale = Math.min(1, maxDim / Math.max(source.width, source.height));
    const canvas = document.createElement("canvas");
    canvas.width = Math.max(1, Math.round(source.width * scale));
    canvas.height = Math.max(1, Math.round(source.height * scale));

    const ctx = canvas.getContext("2d");
    if (!ctx) {
      source.close();
      return file;
    }
    // Flatten transparency onto the site background color, matching ERIS behavior.
    ctx.fillStyle = "#" + Settings.Posts.default_bg_color;
    ctx.fillRect(0, 0, canvas.width, canvas.height);
    ctx.drawImage(source.image, 0, 0, canvas.width, canvas.height);
    source.close();

    const blob = await new Promise<Blob | null>(resolve => canvas.toBlob(resolve, "image/jpeg", 0.8));
    return blob ?? file;
  } catch {
    return file;
  }
}

// Anti-fingerprinting (Firefox resistFingerprinting, Brave, CanvasBlocker) makes canvas reads
// return blank or random pixels instead of failing, which would silently poison the query.
// Probe once with known colors; small noise is tolerated since IQDB only sees a 128px thumbnail.
const PROBE: [number, number, number][] = [[255, 0, 0], [0, 255, 0], [0, 0, 255], [17, 34, 51]];
const PROBE_TOLERANCE = 8;
let probeResult: boolean | undefined;

function canvasReadable (): boolean {
  if (probeResult === undefined) probeResult = probeCanvas();
  return probeResult;
}

function probeCanvas (): boolean {
  try {
    const canvas = document.createElement("canvas");
    canvas.width = PROBE.length;
    canvas.height = 1;
    const ctx = canvas.getContext("2d", { willReadFrequently: true });
    if (!ctx) return false;
    PROBE.forEach(([r, g, b], x) => {
      ctx.fillStyle = `rgb(${r}, ${g}, ${b})`;
      ctx.fillRect(x, 0, 1, 1);
    });
    const data = ctx.getImageData(0, 0, PROBE.length, 1).data;
    return PROBE.every((color, x) => color.every((value, c) => Math.abs(data[(x * 4) + c] - value) <= PROBE_TOLERANCE)
      && data[(x * 4) + 3] === 255);
  } catch {
    return false;
  }
}

/** Test hook: forget the cached probe result. */
export function resetCanvasProbe (): void {
  probeResult = undefined;
}

interface DecodedImage {
  image: CanvasImageSource;
  width: number;
  height: number;
  close: () => void;
}

async function decode (file: File): Promise<DecodedImage> {
  try {
    const bitmap = await createImageBitmap(file);
    return { image: bitmap, width: bitmap.width, height: bitmap.height, close: () => bitmap.close() };
  } catch {
    return decodeViaImage(file);
  }
}

function decodeViaImage (file: File): Promise<DecodedImage> {
  const objectUrl = URL.createObjectURL(file);
  return new Promise<DecodedImage>((resolve, reject) => {
    const img = new Image();
    img.onload = () => resolve({ image: img, width: img.naturalWidth, height: img.naturalHeight, close: () => {} });
    img.onerror = () => reject(new Error("decode failed"));
    img.src = objectUrl;
  }).finally(() => URL.revokeObjectURL(objectUrl));
}
