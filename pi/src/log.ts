export interface LogRecord {
  offset: number;
  at: number;
  bytes: Uint8Array;
}

const DEFAULT_MAX_BYTES = 4 * 1024 * 1024;
const MARK = Uint8Array.from([0x1b, 0x40, 0x12, 0x41, 0x00, 0x1b, 0x40, 0x1d, 0x2a, 0x30, 0x01]);
const MARK_CARRY_BYTES = MARK.length - 1;

export class ReceiveLog {
  private readonly now: () => number;
  private readonly maxBytes: number;
  private records: LogRecord[] = [];
  private pending: Uint8Array[] = [];
  private pendingLength = 0;
  private pendingAt = 0;
  private _session: string | null = null;
  private _ended = true;
  private _startOffset = 0;
  private _endOffset = 0;
  private _lastMeasurementStart: number | null = null;
  private carry: Uint8Array = new Uint8Array(0);

  constructor(options: { now: () => number; maxBytes?: number }) {
    this.now = options.now;
    this.maxBytes = options.maxBytes ?? DEFAULT_MAX_BYTES;
  }

  get session(): string | null {
    return this._session;
  }

  get ended(): boolean {
    return this._ended;
  }

  get startOffset(): number {
    return this._startOffset;
  }

  get endOffset(): number {
    return this._endOffset;
  }

  get lastMeasurementStart(): number | null {
    if (this._lastMeasurementStart === null) return null;
    if (this._lastMeasurementStart < this._startOffset) return null;
    return this._lastMeasurementStart;
  }

  begin(session: string): void {
    this.records = [];
    this.pending = [];
    this.pendingLength = 0;
    this.pendingAt = 0;
    this._session = session;
    this._ended = false;
    this._startOffset = 0;
    this._endOffset = 0;
    this._lastMeasurementStart = null;
    this.carry = new Uint8Array(0);
  }

  append(bytes: Uint8Array): void {
    if (bytes.length === 0) return;
    if (this.pendingLength === 0) {
      this.pendingAt = this.now();
    }
    const copy = new Uint8Array(bytes.length);
    copy.set(bytes);
    this.pending.push(copy);
    this.pendingLength += copy.length;
  }

  flush(): LogRecord | null {
    if (this.pendingLength === 0) return null;
    const bytes = new Uint8Array(this.pendingLength);
    let pos = 0;
    for (const chunk of this.pending) {
      bytes.set(chunk, pos);
      pos += chunk.length;
    }
    const record: LogRecord = { offset: this._endOffset, at: this.pendingAt, bytes };
    this.pending = [];
    this.pendingLength = 0;
    this.pendingAt = 0;
    this.detectLastMeasurement(record.offset, bytes);
    this.records.push(record);
    this._endOffset += bytes.length;
    this.trim();
    return record;
  }

  private detectLastMeasurement(recordOffset: number, bytes: Uint8Array): void {
    const carryLength = this.carry.length;
    const combined = new Uint8Array(carryLength + bytes.length);
    combined.set(this.carry, 0);
    combined.set(bytes, carryLength);
    for (let i = 0; i + MARK.length <= combined.length; i++) {
      let match = true;
      for (let j = 0; j < MARK.length; j++) {
        if (combined[i + j] !== MARK[j]) {
          match = false;
          break;
        }
      }
      if (match) {
        this._lastMeasurementStart = recordOffset - carryLength + i;
      }
    }
    const keep = Math.min(MARK_CARRY_BYTES, combined.length);
    this.carry = combined.slice(combined.length - keep);
  }

  end(): LogRecord | null {
    const record = this.flush();
    this._ended = true;
    return record;
  }

  canResume(session: string, offset: number): boolean {
    if (session !== this._session) return false;
    if (!Number.isInteger(offset)) return false;
    return offset >= this._startOffset && offset <= this._endOffset;
  }

  readFrom(offset: number): LogRecord[] {
    if (!Number.isInteger(offset)) return [];
    if (offset < this._startOffset || offset > this._endOffset) return [];
    const out: LogRecord[] = [];
    for (const record of this.records) {
      const recordEnd = record.offset + record.bytes.length;
      if (recordEnd <= offset) continue;
      if (record.offset >= offset) {
        out.push({ offset: record.offset, at: record.at, bytes: record.bytes });
      } else {
        const cut = offset - record.offset;
        out.push({ offset, at: record.at, bytes: record.bytes.subarray(cut) });
      }
    }
    return out;
  }

  private trim(): void {
    let total = 0;
    for (const record of this.records) {
      total += record.bytes.length;
    }
    while (total > this.maxBytes && this.records.length > 0) {
      const removed = this.records.shift()!;
      total -= removed.bytes.length;
      this._startOffset = removed.offset + removed.bytes.length;
    }
    if (this.records.length === 0) {
      this._startOffset = this._endOffset;
    }
  }
}
