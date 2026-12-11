// Read only routing intent, never store recovery tokens here.
export function isRecoveryReturn(href) {
  const url = new URL(href);
  const hash = new URLSearchParams(url.hash.slice(1));
  return ['recovery','invite'].includes(hash.get('type')) || hash.has('error') || url.searchParams.has('error') || url.pathname.endsWith('/update-password');
}
