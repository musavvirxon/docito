DO $migration$
DECLARE
  definition text;
BEGIN
  SELECT pg_get_functiondef('public.homepage_unified_search(text,text)'::regprocedure) INTO definition;
  IF position('WHERE d.verified = true' IN definition) = 0 THEN
    RAISE EXCEPTION 'Unexpected search definition; refusing unsafe replacement';
  END IF;
  definition := replace(definition, 'WHERE d.verified = true', 'WHERE d.verified = true AND COALESCE(p.profile_visibility, ''public'') = ''public''');
  EXECUTE definition;
END;
$migration$;
REVOKE ALL ON FUNCTION public.homepage_unified_search(text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.homepage_unified_search(text,text) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.get_public_doctor_profiles()
RETURNS TABLE(user_id uuid, full_name text, avatar_url text, is_verified boolean, role public.user_role, username text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $function$
  SELECT p.user_id, p.full_name, p.avatar_url, p.is_verified, p.role, p.username
  FROM public.profiles p
  WHERE COALESCE(p.profile_visibility, 'public') = 'public'
    AND EXISTS (SELECT 1 FROM public.doctors d WHERE d.user_id = p.user_id AND d.verified = true);
$function$;
REVOKE ALL ON FUNCTION public.get_public_doctor_profiles() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_doctor_profiles() TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.get_public_doctor_profile(slug_or_id text)
RETURNS TABLE(id uuid, user_id uuid, username text, custom_profile_link text, full_name text, avatar_url text, gender text, specialty text, bio text, languages text[], consultation_fee numeric, verified boolean, years_experience integer, average_rating numeric, num_reviews integer, consultation_types text[], accepts_new_patients boolean, practice_id uuid, practice_name text, practice_city text, practice_country text, practice_verified boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $function$
  SELECT d.id, d.user_id, p.username, d.custom_profile_link, p.full_name, p.avatar_url,
    p.gender::text, d.specialty, d.bio, d.languages, d.consultation_fee,
    d.verified, d.years_experience, d.average_rating, d.num_reviews,
    d.consultation_types, d.accepts_new_patients, d.practice_id,
    pr.name, pr.city, pr.country, pr.verified
  FROM public.doctors d
  JOIN public.profiles p ON p.user_id = d.user_id
  LEFT JOIN public.practices pr ON pr.id = d.practice_id
  WHERE d.verified = true
    AND COALESCE(p.profile_visibility, 'public') = 'public'
    AND (
      d.id = CASE WHEN trim(slug_or_id) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN trim(slug_or_id)::uuid ELSE NULL::uuid END
      OR lower(d.custom_profile_link) = lower(trim(slug_or_id))
      OR lower(p.username) = lower(trim(slug_or_id))
    )
  LIMIT 1;
$function$;
REVOKE ALL ON FUNCTION public.get_public_doctor_profile(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_doctor_profile(text) TO anon, authenticated, service_role;