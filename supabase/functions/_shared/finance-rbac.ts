// Shared finance/payroll RBAC helper: requires entity admin, super_admin, billing_manager,
// or explicit can_manage_billing permission (not ordinary facility staff membership).

const FINANCE_ROLES = new Set([
  "super_admin",
  "admin",
  "clinic_admin",
  "pharmacy_admin",
  "lab_admin",
  "imaging_admin",
  "billing_manager",
  "manager",
]);

export async function assertFinanceManagementAccess(
  userClient: any,
  entityType: string,
  entityId: string,
): Promise<boolean> {
  const { data: scopes, error } = await userClient.rpc("get_my_entity_scopes");
  if (error || !Array.isArray(scopes)) return false;

  const normalizedType = String(entityType || "").toLowerCase().trim();
  const matching = scopes.filter((s: any) => {
    const st = String(s?.entity_type || "").toLowerCase().trim();
    const typeMatches =
      st === normalizedType ||
      (normalizedType === "clinic" && st === "practice") ||
      (normalizedType === "practice" && st === "clinic");
    return typeMatches && String(s?.entity_id || "") === String(entityId);
  });

  for (const s of matching) {
    if (s?.is_admin === true) return true;
    const role = String(s?.scope_role || "").toLowerCase().trim();
    if (FINANCE_ROLES.has(role)) return true;
    const perms = (s?.permissions && typeof s.permissions === "object") ? s.permissions : {};
    if (perms.can_manage_billing === true || perms.can_manage_finance === true || perms.can_manage_payroll === true) {
      return true;
    }
  }
  return false;
}