export function readEnvironment(
  doc: Document,
  loc: Location,
  secure: boolean,
): { serverSupported: boolean; servedFrom: string | null; copySupported: boolean } {
  const sourceMeta = doc.querySelector('meta[name="time-grapher-source"]');
  return {
    serverSupported: loc.protocol !== 'https:',
    servedFrom: sourceMeta ? loc.host : null,
    copySupported: secure,
  };
}
