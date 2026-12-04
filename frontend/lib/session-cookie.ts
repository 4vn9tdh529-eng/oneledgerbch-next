export const SESSION_COOKIE = 'oneledger_session';

export function sessionCookieOptions(request: Request) {
  return {
    httpOnly: true,
    secure: process.env.NODE_ENV === 'production' || new URL(request.url).protocol === 'https:',
    sameSite: 'lax' as const,
    path: '/',
  };
}
