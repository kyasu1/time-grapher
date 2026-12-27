export const PROTOCOL_VERSION = 1;

export type DeviceState = 'ready' | 'missing' | 'ambiguous' | 'error';

export type ClientMessage = {
  type: 'open';
  protocol: 1;
  session: string | null;
  offset: number;
};

export type ServerMessage =
  | {
      type: 'hello';
      protocol: 1;
      resume: 'new' | 'ok' | 'gap';
      session: string | null;
      offset: number;
      device: DeviceState;
      now: number;
    }
  | { type: 'data'; offset: number; at: number; b64: string }
  | { type: 'device'; state: DeviceState; session: string | null; now: number }
  | { type: 'clock'; now: number; lastMeasurement: number | null };

const DEVICE_STATES = new Set<string>(['ready', 'missing', 'ambiguous', 'error']);
const RESUME_MODES = new Set<string>(['new', 'ok', 'gap']);

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function isNonNegativeInteger(value: unknown): value is number {
  return typeof value === 'number' && Number.isInteger(value) && value >= 0;
}

function isNonNegativeNumber(value: unknown): value is number {
  return typeof value === 'number' && Number.isFinite(value) && value >= 0;
}

function isSession(value: unknown): value is string | null {
  return value === null || typeof value === 'string';
}

function isDeviceState(value: unknown): value is DeviceState {
  return typeof value === 'string' && DEVICE_STATES.has(value);
}

function parseJson(text: string): unknown | null {
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
}

export function parseClientMessage(text: string): ClientMessage | null {
  const value = parseJson(text);
  if (!isRecord(value)) return null;
  if (value.type !== 'open') return null;
  if (value.protocol !== PROTOCOL_VERSION) return null;
  if (!isSession(value.session)) return null;
  if (!isNonNegativeInteger(value.offset)) return null;
  return {
    type: 'open',
    protocol: 1,
    session: value.session,
    offset: value.offset,
  };
}

export function parseServerMessage(text: string): ServerMessage | null {
  const value = parseJson(text);
  if (!isRecord(value)) return null;
  switch (value.type) {
    case 'hello':
      if (value.protocol !== PROTOCOL_VERSION) return null;
      if (typeof value.resume !== 'string' || !RESUME_MODES.has(value.resume)) return null;
      if (!isSession(value.session)) return null;
      if (!isNonNegativeInteger(value.offset)) return null;
      if (!isDeviceState(value.device)) return null;
      if (!isNonNegativeNumber(value.now)) return null;
      return {
        type: 'hello',
        protocol: 1,
        resume: value.resume as 'new' | 'ok' | 'gap',
        session: value.session,
        offset: value.offset,
        device: value.device,
        now: value.now,
      };
    case 'data':
      if (!isNonNegativeInteger(value.offset)) return null;
      if (!isNonNegativeNumber(value.at)) return null;
      if (typeof value.b64 !== 'string') return null;
      return {
        type: 'data',
        offset: value.offset,
        at: value.at,
        b64: value.b64,
      };
    case 'device':
      if (!isDeviceState(value.state)) return null;
      if (!isSession(value.session)) return null;
      if (!isNonNegativeNumber(value.now)) return null;
      return {
        type: 'device',
        state: value.state,
        session: value.session,
        now: value.now,
      };
    case 'clock': {
      if (!isNonNegativeNumber(value.now)) return null;
      const lastMeasurement = isNonNegativeInteger(value.lastMeasurement)
        ? value.lastMeasurement
        : null;
      return { type: 'clock', now: value.now, lastMeasurement };
    }
    default:
      return null;
  }
}
