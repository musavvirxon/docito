export const PATIENT_SEARCH_PAGE_SIZE = 25;

export function normalizePatientSearch(value: string): string {
  return value.trim().replace(/\s+/g, " ").slice(0, 100);
}

export function canSearchClinicPatients(userId: string | undefined, clinicId: string | null, permitted: boolean): boolean {
  return Boolean(userId && clinicId && permitted);
}