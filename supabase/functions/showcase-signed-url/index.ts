import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-supabase-client-platform",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
    if (!supabaseUrl || !serviceKey) {
      return new Response(JSON.stringify({ error: "Server not configured" }), {
        status: 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const body = await req.json().catch(() => ({}));
    const path = typeof body?.path === "string" ? body.path.trim() : "";
    const rawExpires = Number(body?.expiresIn ?? 60 * 60);
    const expiresIn = Math.min(Math.max(Number.isFinite(rawExpires) ? Math.floor(rawExpires) : 3600, 60), 60 * 60 * 6);

    if (!path || path.includes("..")) {
      return new Response(JSON.stringify({ error: "Invalid path" }), {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const service = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    // Check if caller is super_admin (can preview unpublished showcase files)
    let isSuperAdmin = false;
    const authHeader = req.headers.get("Authorization");
    if (authHeader && anonKey) {
      const userClient = createClient(supabaseUrl, anonKey, {
        global: { headers: { Authorization: authHeader } },
        auth: { persistSession: false, autoRefreshToken: false },
      });
      const { data: { user } } = await userClient.auth.getUser();
      if (user) {
        const { data: role } = await service
          .from("user_roles")
          .select("role")
          .eq("user_id", user.id)
          .eq("role", "super_admin")
          .maybeSingle();
        isSuperAdmin = Boolean(role);
      }
    }

    if (!isSuperAdmin) {
      // Verify path belongs to a published showcase page or a visible asset on a published page
      const { data: pubPage } = await service
        .from("showcase_pages")
        .select("id")
        .eq("video_storage_path", path)
        .eq("is_published", true)
        .maybeSingle();

      let allowed = Boolean(pubPage);
      if (!allowed) {
        const { data: pubAsset } = await service
          .from("showcase_assets")
          .select("id, page_id, showcase_pages!inner(is_published)")
          .eq("storage_path", path)
          .eq("is_visible", true)
          .eq("showcase_pages.is_published", true)
          .maybeSingle();
        allowed = Boolean(pubAsset);
      }

      if (!allowed) {
        return new Response(JSON.stringify({ error: "Not found" }), {
          status: 404,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        });
      }
    }

    const { data, error } = await service.storage
      .from("showcase")
      .createSignedUrl(path, expiresIn);

    if (error || !data?.signedUrl) {
      return new Response(JSON.stringify({ error: "Could not sign URL" }), {
        status: 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    return new Response(JSON.stringify({ signedUrl: data.signedUrl }), {
      status: 200,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  } catch {
    return new Response(JSON.stringify({ error: "Failed to generate URL" }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
});