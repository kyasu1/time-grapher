import { describe, it, expect } from 'vitest';
import {
  PROTOCOL_VERSION,
  parseClientMessage,
  parseServerMessage,
  type ServerMessage,
} from '../src/protocol-pi';

describe('parseClientMessage', () => {
  it('正しい open を読む', () =>
    expect(
      parseClientMessage('{"type":"open","protocol":1,"session":null,"offset":0}'),
    ).toEqual({ type: 'open', protocol: 1, session: null, offset: 0 }));

  it('session が文字列の open を読む', () =>
    expect(
      parseClientMessage('{"type":"open","protocol":1,"session":"abc","offset":5}'),
    ).toEqual({ type: 'open', protocol: 1, session: 'abc', offset: 5 }));

  it.each([
    '',
    '[]',
    '{"type":"open"}',
    '{"type":"open","protocol":2,"session":null,"offset":0}',
    '{"type":"open","protocol":1,"session":null,"offset":-1}',
    '{"type":"open","protocol":1,"session":null,"offset":1.5}',
    '{"type":"open","protocol":1,"session":null,"offset":"0"}',
    '{"type":"open","protocol":1,"session":5,"offset":0}',
    '{"type":"other","protocol":1,"session":null,"offset":0}',
    '{"type":"open","protocol":1,"session":null}',
  ])('不正な open は null: %s', (t) => expect(parseClientMessage(t)).toBeNull());

  it('プロトコル版は 1', () => expect(PROTOCOL_VERSION).toBe(1));
});

describe('parseServerMessage', () => {
  it.each<ServerMessage>([
    {
      type: 'hello',
      protocol: 1,
      resume: 'new',
      session: null,
      offset: 0,
      device: 'ready',
      now: 123,
    },
    {
      type: 'hello',
      protocol: 1,
      resume: 'ok',
      session: 'abc',
      offset: 3,
      device: 'missing',
      now: 456,
    },
    { type: 'data', offset: 10, at: 20, b64: 'AQID' },
    { type: 'device', state: 'ambiguous', session: null, now: 789 },
    { type: 'clock', now: 1000, lastMeasurement: null },
    { type: 'clock', now: 1000, lastMeasurement: 0 },
    { type: 'clock', now: 1000, lastMeasurement: 436 },
  ])('往復して同じ値になる: %o', (msg) =>
    expect(parseServerMessage(JSON.stringify(msg))).toEqual(msg));

  it.each([
    ['項目なし', '{"type":"clock","now":1000}'],
    ['-1', '{"type":"clock","now":1000,"lastMeasurement":-1}'],
    ['1.5', '{"type":"clock","now":1000,"lastMeasurement":1.5}'],
    ['"1"', '{"type":"clock","now":1000,"lastMeasurement":"1"}'],
  ])('clock の lastMeasurement が不正なら null: %s', (_label, text) =>
    expect(parseServerMessage(text)).toEqual({ type: 'clock', now: 1000, lastMeasurement: null }));

  it.each([
    '',
    '[]',
    '{"type":"unknown"}',
    '{"type":"hello","protocol":1,"resume":"new","session":null,"offset":0,"device":"ready"}',
    '{"type":"hello","protocol":2,"resume":"new","session":null,"offset":0,"device":"ready","now":1}',
    '{"type":"hello","protocol":1,"resume":"bad","session":null,"offset":0,"device":"ready","now":1}',
    '{"type":"hello","protocol":1,"resume":"new","session":null,"offset":0,"device":"bad","now":1}',
    '{"type":"hello","protocol":1,"resume":"new","session":5,"offset":0,"device":"ready","now":1}',
    '{"type":"hello","protocol":1,"resume":"new","session":null,"offset":-1,"device":"ready","now":1}',
    '{"type":"hello","protocol":1,"resume":"new","session":null,"offset":1.5,"device":"ready","now":1}',
    '{"type":"data","offset":0,"at":1}',
    '{"type":"data","offset":-1,"at":1,"b64":""}',
    '{"type":"data","offset":0,"at":"x","b64":""}',
    '{"type":"data","offset":0,"at":1,"b64":5}',
    '{"type":"device","state":"ready","session":null}',
    '{"type":"device","state":"bad","session":null,"now":1}',
    '{"type":"clock"}',
    '{"type":"clock","now":"x"}',
  ])('不正なメッセージは null: %s', (t) => expect(parseServerMessage(t)).toBeNull());
});
