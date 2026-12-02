import type { ReactNode } from "react";
import { Navigate, useLocation } from "react-router-dom";
import { Loader2 } from "lucide-react";
import { useAuth } from "@/contexts/AuthContext";
import { bookingSignInRedirect } from "@/lib/bookingAccess";

export default function RequireBookingAccount({ children }: { children: ReactNode }) {
  const { user, loading, bootstrapped } = useAuth();
  const location = useLocation();
  if (loading || !bootstrapped) {
    return <div className="min-h-[50svh] flex items-center justify-center" aria-busy="true"><Loader2 className="h-6 w-6 animate-spin text-muted-foreground" /></div>;
  }
  const redirect = bookingSignInRedirect(Boolean(user), location.pathname, location.search, location.hash);
  if (redirect) return <Navigate to={redirect} replace />;
  return <>{children}</>;
}