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
    const source = readdirSync(srcDir)
      .filter((name: string) => name.endsWith('.elm'))
      .map((name: string) => readFileSync(join(srcDir, name), 'utf8'))
      .join('\n');
    const bracketed = [...html.matchAll(/［([^［］]+)］/g)].map((match) => match[1]);
    const missing = [...new Set(bracketed)].filter((text) => !source.includes(text));
    expect(missing).toEqual([]);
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
