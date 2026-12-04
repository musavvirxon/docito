// Server-side trial and subscription entitlement check for analytics edge functions.
// Mirrors src/lib/subscriptionAccess.ts rules using the user-scoped get_my_access_status RPC.

export interface SubscriptionCheckResult {
  allowed: boolean;
  reason?: "trial_expired" | "payment_due";
}

export async function requireActiveSubscriptionOrTrial(
  userClient: any,
  serviceClient: any,
  userId: string,
): Promise<SubscriptionCheckResult> {
  // Super admins always have access
  const { data: superRole } = await serviceClient
    .from("user_roles")
    .select("role")
    .eq("user_id", userId)
    .eq("role", "super_admin")
    .maybeSingle();
  if (superRole) return { allowed: true };

  const { data, error } = await userClient.rpc("get_my_access_status");
  if (error || !data) {
    // Fail closed if entitlement check cannot be verified
    return { allowed: false, reason: "trial_expired" };
  }

  const row = Array.isArray(data) ? data[0] : data;
  if (!row || row.applies === false) return { allowed: true };

  const now = Date.now();
  const subStatus = String(row.subscription_status || "").toLowerCase();
  const periodEnd = row.current_period_end ? Date.parse(row.current_period_end) : null;

  if (subStatus === "active" || subStatus === "trialing") {
    if (periodEnd !== null && !Number.isNaN(periodEnd) && periodEnd < now) {
      return { allowed: false, reason: "payment_due" };
    }
    return { allowed: true };
  }

  if (subStatus === "past_due" || subStatus === "unpaid" || subStatus === "canceled" || subStatus === "expired") {
    return { allowed: false, reason: "payment_due" };
  }

  const trialEnd = row.trial_ends_at ? Date.parse(row.trial_ends_at) : null;
  if (trialEnd !== null && !Number.isNaN(trialEnd) && trialEnd > now) {
    return { allowed: true };
  }

  return { allowed: false, reason: "trial_expired" };
}