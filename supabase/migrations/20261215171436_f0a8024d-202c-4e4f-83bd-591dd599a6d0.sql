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
  SELECT DISTINCT ON (pat.user_id) pat.user_id, pat.full_name::text, pat.email::text, pat.phone::text, a.appointment_date,
    COALESCE(doc.full_name, 'Doctor')::text, 'active'::text
  FROM public.appointments a JOIN public.profiles pat ON pat.user_id=a.patient_id
  LEFT JOIN public.doctors d ON d.id=a.doctor_id LEFT JOIN public.profiles doc ON doc.user_id=d.user_id
  WHERE a.practice_id=p_practice_id AND a.status IS DISTINCT FROM 'canceled'
  ORDER BY pat.user_id, a.appointment_date DESC NULLS LAST
  LIMIT greatest(0, coalesce(p_limit_count,20));
END;
$function$;
REVOKE ALL ON FUNCTION public.get_practice_patients(uuid,integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_practice_patients(uuid,integer) TO authenticated, service_role;

DO $tests$
DECLARE clinic uuid; owner_id uuid; other_clinic uuid; result_count integer; old_sub text := current_setting('request.jwt.claim.sub',true);
BEGIN
 IF has_function_privilege('anon','public.search_clinic_patients(uuid,text,integer,integer)','EXECUTE') THEN RAISE EXCEPTION 'Anonymous search grant'; END IF;
 SELECT id,admin_id INTO clinic,owner_id FROM public.practices WHERE admin_id IS NOT NULL ORDER BY id LIMIT 1;
 IF clinic IS NOT NULL THEN
  PERFORM set_config('request.jwt.claim.sub','',true);
  BEGIN PERFORM public.search_clinic_patients(clinic,'',26,0); RAISE EXCEPTION 'Signed-out search allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  PERFORM set_config('request.jwt.claim.sub',owner_id::text,true);
  SELECT count(*) INTO result_count FROM public.search_clinic_patients(clinic,'',26,0);
  IF result_count>26 THEN RAISE EXCEPTION 'Search page exceeded bound'; END IF;
  SELECT count(*) INTO result_count FROM public.search_clinic_patients(clinic,'nonexistent-record-' || gen_random_uuid()::text,26,0);
  IF result_count<>0 THEN RAISE EXCEPTION 'Search returned nonmatching records'; END IF;
  SELECT p.id INTO other_clinic FROM public.practices p WHERE p.admin_id IS DISTINCT FROM owner_id AND NOT EXISTS(SELECT 1 FROM public.clinic_staff cs WHERE cs.practice_id=p.id AND cs.user_id=owner_id AND cs.status='active' AND cs.can_manage_patients IS TRUE) LIMIT 1;
  IF other_clinic IS NOT NULL AND NOT public.has_role(owner_id,'super_admin'::public.app_role) THEN
   BEGIN PERFORM public.search_clinic_patients(other_clinic,'',26,0); RAISE EXCEPTION 'Other clinic search allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
   IF EXISTS(SELECT 1 FROM public.get_practice_patients(other_clinic,20)) THEN RAISE EXCEPTION 'Legacy list leaked other clinic'; END IF;
  END IF;
 END IF;
 PERFORM set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);
END;
$tests$;