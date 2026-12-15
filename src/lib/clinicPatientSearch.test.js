import { describe, expect, test } from "bun:test";
import { canSearchClinicPatients, normalizePatientSearch } from "./clinicPatientSearch";

describe("clinic patient search", () => {
  test("requires a signed-in user", () => {
    expect(canSearchClinicPatients(undefined, "clinic", true)).toBe(false);
  });
  test("requires a clinic and patient access permission", () => {
    expect(canSearchClinicPatients("staff", null, true)).toBe(false);
    expect(canSearchClinicPatients("staff", "clinic", false)).toBe(false);
    expect(canSearchClinicPatients("staff", "clinic", true)).toBe(true);
  });
  test("normalizes names without interpreting wildcard characters", () => {
    expect(normalizePatientSearch("  Amina   Karimova  ")).toBe("Amina Karimova");
    expect(normalizePatientSearch("%_")).toBe("%_");
  });
});