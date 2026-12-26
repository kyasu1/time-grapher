export const MAX_CAPTURE_BYTES = 4 * 1024 * 1024;

export class Capture {
  private chunks: Uint8Array[] = [];
  private total = 0;
  full = false;

  append(data: Uint8Array): boolean {
    if (this.full) return true;
    const room = MAX_CAPTURE_BYTES - this.total;
    if (data.length >= room) {
      this.chunks.push(data.subarray(0, room));
      this.total = MAX_CAPTURE_BYTES;
      this.full = true;
    } else {
      this.chunks.push(data);
      this.total += data.length;
    }
    return this.full;
  }

  size(): { bytes: number; full: boolean } {
    return { bytes: this.total, full: this.full };
  }

  clear(): void {
    this.chunks = [];
    this.total = 0;
    this.full = false;
  }

  bytes(): Uint8Array {
    const out = new Uint8Array(this.total);
    let offset = 0;
    for (const chunk of this.chunks) {
      out.set(chunk, offset);
      offset += chunk.length;
    }
    return out;
  }
}

export function captureFilename(date: Date = new Date()): string {
  const pad = (n: number, w = 2) => String(n).padStart(w, '0');
  return `${date.getFullYear()}${pad(date.getMonth() + 1)}${pad(date.getDate())}_${pad(date.getHours())}${pad(date.getMinutes())}${pad(date.getSeconds())}.bin`;
}
