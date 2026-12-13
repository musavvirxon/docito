CREATE OR REPLACE FUNCTION public.get_practice_patients(p_practice_id uuid, p_limit_count integer DEFAULT 20)
RETURNS TABLE(id uuid, full_name text, email text, phone text, last_visit date, doctor_name text, status text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO public
AS $function$
BEGIN
  IF auth.uid() IS NULL OR NOT (
    EXISTS (SELECT 1 FROM public.practices p WHERE p.id=p_practice_id AND p.admin_id=auth.uid())
    OR EXISTS (SELECT 1 FROM public.clinic_staff cs WHERE cs.practice_id=p_practice_id AND cs.user_id=auth.uid() AND cs.status='active' AND cs.can_manage_patients IS TRUE)
    OR public.has_role(auth.uid(), 'super_admin'::public.app_role)
  ) THEN RETURN; END IF;
  RETURN QUERY
  SELECT DISTINCT ON (pat.user_id) pat.user_id, pat.full_name, pat.email, pat.phone, a.appointment_date,
    COALESCE(doc.full_name, 'Doctor')::text, 'active'::text
  FROM public.appointments a JOIN public.profiles pat ON pat.user_id=a.patient_id
  LEFT JOIN public.doctors d ON d.id=a.doctor_id LEFT JOIN public.profiles doc ON doc.user_id=d.user_id
  WHERE a.practice_id=p_practice_id AND a.status IS DISTINCT FROM 'cancelled'
  ORDER BY pat.user_id, a.appointment_date DESC NULLS LAST
  LIMIT greatest(0, coalesce(p_limit_count,20));
END;
$function$;
REVOKE ALL ON FUNCTION public.get_practice_patients(uuid,integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_practice_patients(uuid,integer) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.search_clinic_patients(p_practice_id uuid, p_query text DEFAULT '', p_limit integer DEFAULT 26, p_offset integer DEFAULT 0)
RETURNS TABLE(id uuid, full_name text, email text, phone text, last_visit date, status text, source text)
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO public
AS $function$
DECLARE
  q text := lower(regexp_replace(trim(coalesce(p_query,'')), '\s+', ' ', 'g'));
  digits text := regexp_replace(coalesce(p_query,''), '[^0-9]', '', 'g');
BEGIN
  IF auth.uid() IS NULL OR p_practice_id IS NULL OR NOT (
    p_practice_id IN (SELECT public.get_admin_practice_ids(auth.uid()))
    OR EXISTS (SELECT 1 FROM public.clinic_staff cs WHERE cs.practice_id=p_practice_id AND cs.user_id=auth.uid() AND cs.status='active' AND cs.can_manage_patients IS TRUE)
    OR public.has_role(auth.uid(), 'super_admin'::public.app_role)
  ) THEN RAISE EXCEPTION 'Patient search is not authorized' USING ERRCODE='42501'; END IF;
  IF length(q)>100 THEN RAISE EXCEPTION 'Search is too long' USING ERRCODE='22023'; END IF;
  RETURN QUERY
  WITH records AS (
    SELECT r.id,r.full_name,r.email,r.phone,r.last_visit,r.status,'registered'::text AS source
    FROM public.get_practice_patients(p_practice_id,2147483647) r
    UNION ALL
    SELECT fp.id,fp.full_name,fp.email,fp.phone,NULL::date,fp.status,'facility'::text
    FROM public.facility_patients fp WHERE fp.facility_id=p_practice_id AND fp.facility_type IN ('clinic','practice')
    UNION ALL
    SELECT dp.id,dp.full_name::text,dp.email::text,dp.phone::text,NULL::date,dp.status::text,'doctor'::text
    FROM public.doctor_patients dp JOIN public.doctors d ON d.id=dp.doctor_id
    WHERE d.practice_id=p_practice_id AND dp.merged_into_user_id IS NULL
  )
  SELECT r.id,r.full_name,r.email,r.phone,r.last_visit,r.status,r.source FROM records r
  WHERE q='' OR position(q in lower(coalesce(r.full_name,'')))>0
    OR position(q in lower(coalesce(r.email,'')))>0 OR position(q in r.id::text)>0
    OR (length(digits)>=2 AND position(digits in regexp_replace(coalesce(r.phone,''),'[^0-9]','','g'))>0)
  ORDER BY lower(coalesce(r.full_name,'')),r.source,r.id
  LIMIT least(51,greatest(1,coalesce(p_limit,26))) OFFSET least(100000,greatest(0,coalesce(p_offset,0)));
END;
$function$;
REVOKE ALL ON FUNCTION public.search_clinic_patients(uuid,text,integer,integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.search_clinic_patients(uuid,text,integer,integer) TO authenticated, service_role;