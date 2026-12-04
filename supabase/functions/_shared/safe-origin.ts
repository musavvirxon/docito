// Shared allowlisted origin validation, HTML escaping, and CSV formula neutralization.

const DEFAULT_APP_ORIGIN = "https://docito.app";

const ALLOWED_EXACT_HOSTS = new Set([
  "docito.app",
  "www.docito.app",
  "docito.live",
  "www.docito.live",
  "landing.docito.live",
  "docito.lovable.app",
  "localhost",
  "127.0.0.1",
]);

function isAllowedHost(hostname: string): boolean {
  const host = hostname.toLowerCase();
  if (ALLOWED_EXACT_HOSTS.has(host)) return true;
  if (host.endsWith(".lovable.app") || host.endsWith(".lovableproject.com")) return true;
  return false;
}

/**
 * Validates that a caller-supplied URL points to an approved Docito origin.
 * Returns the validated URL string, or fallbackUrl if invalid/unapproved.
 */
export function validateAllowedReturnUrl(
  rawUrl: unknown,
  fallbackPath = "/dashboard",
): string {
  const fallbackBase = getApprovedOrigin(Deno.env.get("FRONTEND_URL"));
  const fallback = `${fallbackBase}${fallbackPath.startsWith("/") ? fallbackPath : `/${fallbackPath}`}`;

  if (typeof rawUrl !== "string" || !rawUrl.trim()) return fallback;
  try {
    const parsed = new URL(rawUrl.trim());
    const isLocal = parsed.hostname === "localhost" || parsed.hostname === "127.0.0.1";
    if (parsed.protocol !== "https:" && !(isLocal && parsed.protocol === "http:")) {
      return fallback;
    }
    if (parsed.username || parsed.password) return fallback;
    if (!isAllowedHost(parsed.hostname)) return fallback;
    return parsed.toString();
  } catch {
    return fallback;
  }
}

/**
 * Returns a validated origin (scheme + host + optional port) from a caller-supplied URL,
 * falling back to https://docito.app if unapproved.
 */
export function getApprovedOrigin(rawUrl: unknown): string {
  if (typeof rawUrl !== "string" || !rawUrl.trim()) return DEFAULT_APP_ORIGIN;
  try {
    const parsed = new URL(rawUrl.trim());
    const isLocal = parsed.hostname === "localhost" || parsed.hostname === "127.0.0.1";
    if (parsed.protocol !== "https:" && !(isLocal && parsed.protocol === "http:")) {
      return DEFAULT_APP_ORIGIN;
    }
    if (!isAllowedHost(parsed.hostname)) return DEFAULT_APP_ORIGIN;
    return parsed.origin;
  } catch {
    return DEFAULT_APP_ORIGIN;
  }
}

/** Escapes HTML special characters to prevent markup/script injection in emails and SSR pages. */
export function escapeHtml(value: unknown): string {
  return String(value ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

/** Neutralizes spreadsheet formula prefixes (=, +, -, @, tab, CR) and quotes CSV cells safely. */
export function escapeCsvCellSafe(value: unknown): string {
  let s = value === null || value === undefined ? "" : String(value);
  if (/^[=+\-@\t\r]/.test(s)) {
    s = `'${s}`;
  }
  if (/[",\r\n]/.test(s)) {
    return `"${s.replace(/"/g, '""')}"`;
  }
  return s;
}