/** Match the browser origin against the public request authority. */
export function hasSameOrigin(request: Request): boolean {
  const header = request.headers.get('origin');
  const host = request.headers.get('host');
  if (!header || !host) return false;

  try {
    const origin = new URL(header);
    return header === origin.origin
      && origin.host === host.toLowerCase()
      && origin.protocol === new URL(request.url).protocol;
  } catch {
    return false;
  }
}
