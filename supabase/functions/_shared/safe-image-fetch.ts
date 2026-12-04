// SSRF-safe image fetcher for PDF generation edge functions.
// Restricts outbound fetches strictly to this project's Supabase Storage or approved Docito hosts,
// and disallows HTTP redirects so attacker-controlled URLs cannot reach internal/arbitrary hosts.

const ALLOWED_STATIC_HOSTS = new Set([
  "docito.app",
  "www.docito.app",
  "docito.live",
  "www.docito.live",
  "docito.lovable.app",
]);

export function isAllowedImageUrl(rawUrl: string | null | undefined): string | null {
  if (!rawUrl || typeof rawUrl !== "string") return null;
  const trimmed = rawUrl.trim();
  if (!trimmed) return null;

  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    return null;
  }

  if (parsed.protocol !== "https:") return null;
  if (parsed.username || parsed.password) return null;

  const host = parsed.hostname.toLowerCase();

  // Allow this project's own Supabase Storage URLs only
  const supabaseUrl = Deno.env.get("SUPABASE_URL") || "";
  if (supabaseUrl) {
    try {
      const sb = new URL(supabaseUrl);
      if (host === sb.hostname.toLowerCase() && parsed.pathname.startsWith("/storage/v1/")) {
        return parsed.toString();
      }
    } catch {
      // ignore invalid SUPABASE_URL
    }
  }

  if (ALLOWED_STATIC_HOSTS.has(host)) {
    return parsed.toString();
  }

  return null;
}

export async function safeFetchImageBytes(
  rawUrl: string | null | undefined,
  maxBytes = 2_000_000,
): Promise<{ bytes: Uint8Array; type: "png" | "jpg" | null }> {
  const safeUrl = isAllowedImageUrl(rawUrl);
  if (!safeUrl) return { bytes: new Uint8Array(0), type: null };

  try {
    const res = await fetch(safeUrl, { redirect: "error" });
    if (!res.ok) return { bytes: new Uint8Array(0), type: null };

    const contentType = (res.headers.get("content-type") || "").toLowerCase();
    const ab = await res.arrayBuffer();
    if (ab.byteLength === 0 || ab.byteLength > maxBytes) {
      return { bytes: new Uint8Array(0), type: null };
    }

    const bytes = new Uint8Array(ab);
    const urlLower = safeUrl.toLowerCase();
    const isPng = contentType.includes("png") || urlLower.endsWith(".png");
    const isJpg =
      contentType.includes("jpeg") ||
      contentType.includes("jpg") ||
      urlLower.endsWith(".jpg") ||
      urlLower.endsWith(".jpeg");

    return { bytes, type: isPng ? "png" : isJpg ? "jpg" : null };
  } catch {
    return { bytes: new Uint8Array(0), type: null };
  }
}