import { describe, expect, it } from 'vitest';
import { readEnvironment } from '../src/environment';

function docWithMeta(hasMeta: boolean): Document {
  return {
    querySelector(selector: string) {
      if (hasMeta && selector === 'meta[name="time-grapher-source"]') {
        return { tagName: 'META' } as unknown as Element;
      }
      return null;
    },
  } as unknown as Document;
}

function location(protocol: string, host = 'timegrapher.local'): Location {
  return { protocol, host } as Location;
}

describe('readEnvironment', () => {
  it('http はサーバーを使え、meta がなければ servedFrom は null', () => {
    expect(readEnvironment(docWithMeta(false), location('http:'), false)).toEqual({
      serverSupported: true,
      servedFrom: null,
      copySupported: false,
    });
  });

  it('https はサーバーを使えない', () => {
    expect(readEnvironment(docWithMeta(false), location('https:'), true)).toEqual({
      serverSupported: false,
      servedFrom: null,
      copySupported: true,
    });
  });

  it('meta があれば loc.host を servedFrom にする', () => {
    expect(readEnvironment(docWithMeta(true), location('http:', 'timegrapher.local:8099'), false)).toEqual({
      serverSupported: true,
      servedFrom: 'timegrapher.local:8099',
      copySupported: false,
    });
  });

  it('https でも meta があれば servedFrom は loc.host', () => {
    expect(readEnvironment(docWithMeta(true), location('https:', 'timegrapher.local'), true)).toEqual({
      serverSupported: false,
      servedFrom: 'timegrapher.local',
      copySupported: true,
    });
  });

  it('copySupported は渡した secure をそのまま返す', () => {
    expect(readEnvironment(docWithMeta(false), location('http:'), true)).toEqual({
      serverSupported: true,
      servedFrom: null,
      copySupported: true,
    });
  });
});
