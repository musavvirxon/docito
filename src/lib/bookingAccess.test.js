import { describe, expect, test } from "bun:test";
import { bookingSignInRedirect } from "./bookingAccess";

describe("booking requires an account", () => {
  test("signed-out visitors must sign in for either booking URL", () => {
    for (const path of ["/en/book/doctor-id", "/ru/book-appointment/doctor-id"]) {
      const redirect = new URL(bookingSignInRedirect(false, path), "https://docito.app");
      expect(redirect.pathname).toBe(path.startsWith("/en/") ? "/en/auth" : "/ru/auth");
      expect(redirect.searchParams.get("returnTo")).toBe(path);
    }
  });
  test("signed-in visitors can access booking", () => {
    expect(bookingSignInRedirect(true, "/uz/book/doctor-id")).toBeNull();
  });
  test("return destination preserves selected booking context", () => {
    const redirect = new URL(bookingSignInRedirect(false, "/uz/book/doctor-id", "?referralId=referral-id", "#time"), "https://docito.app");
    expect(redirect.searchParams.get("returnTo")).toBe("/uz/book/doctor-id?referralId=referral-id#time");
  });
});