import { useEffect, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useAuth } from "@/contexts/AuthContext";
import { supabase } from "@/integrations/supabase/client";
import { canSearchClinicPatients, normalizePatientSearch, PATIENT_SEARCH_PAGE_SIZE } from "@/lib/clinicPatientSearch";

export function useClinicPatientSearch(clinicId: string, permitted: boolean) {
  const { user } = useAuth();
  const [input, setInput] = useState("");
  const [debounced, setDebounced] = useState("");
  const [page, setPage] = useState(0);
  const term = normalizePatientSearch(input);
  useEffect(() => {
    const timer = window.setTimeout(() => setDebounced(term), 250);
    return () => window.clearTimeout(timer);
  }, [term]);
  const allowed = canSearchClinicPatients(user?.id, clinicId, permitted);
  const query = useQuery({
    queryKey: ["clinic-patient-search", user?.id, clinicId, debounced, page],
    enabled: allowed && term === debounced,
    queryFn: async () => {
      const { data, error } = await supabase.rpc("search_clinic_patients", {
        p_practice_id: clinicId, p_query: debounced,
        p_limit: PATIENT_SEARCH_PAGE_SIZE + 1, p_offset: page * PATIENT_SEARCH_PAGE_SIZE,
      });
      if (error) throw error;
      return data || [];
    },
    gcTime: 0,
    staleTime: 0,
    retry: false,
  });
  const waiting = term !== debounced || query.isFetching;
  return {
    ...query, allowed, input, page, waiting,
    patients: allowed && !waiting && !query.error ? (query.data || []).slice(0, PATIENT_SEARCH_PAGE_SIZE) : [],
    hasMore: (query.data?.length || 0) > PATIENT_SEARCH_PAGE_SIZE,
    setInput: (value: string) => { setInput(value); setPage(0); },
    previous: () => setPage((value) => Math.max(0, value - 1)),
    next: () => setPage((value) => value + 1),
  };
}