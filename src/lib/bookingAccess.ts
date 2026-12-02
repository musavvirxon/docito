// UI guard only; the booking service independently validates authentication.
export function bookingSignInRedirect(
  signedIn: boolean,
  pathname: string,
  search = "",
  hash = "",
): string | null {
  if (signedIn) return null;
  const language = pathname.match(/^\/([a-z]{2})(?:\/|$)/)?.[1];
  const authPath = language ? `/${language}/auth` : "/auth";
  return `${authPath}?returnTo=${encodeURIComponent(pathname + search + hash)}`;
}