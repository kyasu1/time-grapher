import { describe, expect, it } from 'vitest';
// @ts-expect-error Node の型定義はこのプロジェクトの tsconfig に含めていない
import { existsSync, readFileSync, readdirSync } from 'node:fs';
// @ts-expect-error Node の型定義はこのプロジェクトの tsconfig に含めていない
import { join } from 'node:path';
// @ts-expect-error Node の型定義はこのプロジェクトの tsconfig に含めていない
import { fileURLToPath } from 'node:url';

const repoDir = fileURLToPath(new URL('../..', import.meta.url));
const manualDir = join(repoDir, 'docs', 'manual');
const srcDir = join(repoDir, 'web', 'src');

describe('取扱説明書', () => {
  it('本文の［ ］内の文言がアプリのソースにある', () => {
    const html = readFileSync(join(manualDir, 'index.html'), 'utf8');
    const literals = readdirSync(srcDir)
      .filter((name: string) => name.endsWith('.elm'))
      .flatMap((name: string) =>
        [...readFileSync(join(srcDir, name), 'utf8').matchAll(/"((?:[^"\\]|\\.)*)"/g)].map(
          (match) => match[1],
        ),
      );
    const bracketed = [...html.matchAll(/［([^［］]+)］/g)]
      .map((match) => match[1].trim())
      .filter((text) => text.length > 0);
    const missing = [...new Set(bracketed)].filter(
      (text: string) => !literals.some((literal: string) => literal.includes(text)),
    );
    expect(missing).toEqual([]);
  });

  it('7振動で表示は、グラフがあり測定中でないときに使えると書く', () => {
    const html = readFileSync(join(manualDir, 'index.html'), 'utf8');
    expect(html).toContain(
      '25,200振動（7振動）の時計を1本の線で表示。グラフがあり、測定中でないときに使える。',
    );
  });

  it('複数回の測定の切り替え方を書く', () => {
    const html = readFileSync(join(manualDir, 'index.html'), 'utf8');
    expect(html).toContain(
      '複数回の測定が入ったファイルは最後の測定を表示し、［前の測定］［次の測定］で切り替えられます。',
    );
  });

  it('7振動で表示は、グラフが2625打点で終わり、終端の目盛りで日差を読むと書く', () => {
    const html = readFileSync(join(manualDir, 'index.html'), 'utf8');
    expect(html).toContain(
      '7振動で表示している間は、グラフは2625打点で終わります。日差は線の終わりを終端の目盛り（横表示は右端、縦表示は下端）で読みます。',
    );
  });

  it('外部のスクリプトや読み込みを使わず、PDF が生成されている', () => {
    const html = readFileSync(join(manualDir, 'index.html'), 'utf8');
    const css = readFileSync(join(manualDir, 'manual.css'), 'utf8');
    expect(html).not.toMatch(/<script\b/i);
    const externalRefs = [
      ...html.matchAll(
        /<([a-z0-9-]+)\b[^>]*(?:src|href)\s*=\s*["'](https?:[^"']+)["'][^>]*>/gi,
      ),
    ].map((match) => ({ tag: match[1].toLowerCase(), url: match[2] }));
    expect(externalRefs.length).toBeGreaterThanOrEqual(3);
    expect(externalRefs.every((ref) => ref.tag === 'a')).toBe(true);
    expect(css).not.toMatch(/@import\b/i);
    expect(css).not.toMatch(/url\(\s*["']?https?:/i);
    const pdf = join(manualDir, 'time-grapher-manual.pdf');
    expect(existsSync(pdf)).toBe(true);
    expect(readFileSync(pdf).subarray(0, 5).toString('latin1')).toBe('%PDF-');
  });
});
