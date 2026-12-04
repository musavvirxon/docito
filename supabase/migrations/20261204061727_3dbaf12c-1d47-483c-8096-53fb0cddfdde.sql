-- 1. Lock down assign_initial_role to patient only
CREATE OR REPLACE FUNCTION public.assign_initial_role(p_role text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  IF p_role IS DISTINCT FROM 'patient' THEN
    RAISE EXCEPTION 'Cannot self-assign privileged or clinical role' USING ERRCODE = '42501';
  END IF;
  INSERT INTO public.user_roles (user_id, role)
  VALUES (auth.uid(), 'patient'::public.app_role)
  ON CONFLICT (user_id, role) DO NOTHING;
END;
$function$;

-- 2. Scope get_staff_permissions to self, practice admin of that staff member, super_admin, or service_role
CREATE OR REPLACE FUNCTION public.get_staff_permissions(p_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  permissions jsonb;
BEGIN
  IF auth.role() <> 'service_role'
     AND p_user_id IS DISTINCT FROM auth.uid()
     AND NOT public.has_role(auth.uid(), 'super_admin'::public.app_role)
     AND NOT EXISTS (
       SELECT 1
       FROM public.clinic_staff cs
       JOIN public.practices p ON p.id = cs.practice_id
       WHERE cs.user_id = p_user_id
         AND p.admin_id = auth.uid()
     ) THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;

  SELECT jsonb_build_object(
    'practice_id', cs.practice_id,
    'staff_role', cs.staff_role,
    'can_book_appointments', cs.can_book_appointments,
    'can_view_medical_records', cs.can_view_medical_records,
    'can_manage_billing', cs.can_manage_billing,
    'can_manage_patients', cs.can_manage_patients,
    'can_view_schedule', cs.can_view_schedule,
    'status', cs.status
  )
  INTO permissions
  FROM public.clinic_staff cs
  WHERE cs.user_id = p_user_id
    AND cs.status = 'active'
  LIMIT 1;

  RETURN COALESCE(permissions, '{}'::jsonb);
END;
$function$;

-- 3. Scope get_user_primary_role and get_user_role to self, super_admin, or service_role
CREATE OR REPLACE FUNCTION public.get_user_primary_role(_user_id uuid)
RETURNS public.app_role
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT role
  FROM public.user_roles
  WHERE user_id = _user_id
    AND (
      auth.role() = 'service_role'
      OR _user_id = auth.uid()
      OR public.has_role(auth.uid(), 'super_admin'::public.app_role)
    )
  ORDER BY
    CASE role
      WHEN 'super_admin' THEN 1
      WHEN 'admin' THEN 2
      WHEN 'clinic_admin' THEN 3
      WHEN 'pharmacy_admin' THEN 4
      WHEN 'lab_admin' THEN 5
      WHEN 'imaging_admin' THEN 6
      WHEN 'doctor' THEN 7
      WHEN 'clinic_staff' THEN 8
      WHEN 'pharmacy_staff' THEN 9
      WHEN 'lab_staff' THEN 10
      WHEN 'imaging_staff' THEN 11
      WHEN 'receptionist' THEN 12
      WHEN 'nurse' THEN 13
      WHEN 'billing_manager' THEN 14
      WHEN 'pharmacist' THEN 15
      WHEN 'lab_technician' THEN 16
      WHEN 'internal_lab_tech' THEN 17
      WHEN 'internal_imaging_tech' THEN 18
      WHEN 'patient' THEN 19
      ELSE 20
    END
  LIMIT 1
$function$;

CREATE OR REPLACE FUNCTION public.get_user_role(_user_id uuid)
RETURNS public.app_role
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT role
  FROM public.user_roles
  WHERE user_id = _user_id
    AND (
      auth.role() = 'service_role'
      OR _user_id = auth.uid()
      OR public.has_role(auth.uid(), 'super_admin'::public.app_role)
    )
  ORDER BY
    CASE role
      WHEN 'super_admin' THEN 1
      WHEN 'admin' THEN 2
      WHEN 'doctor' THEN 3
      WHEN 'staff' THEN 4
      WHEN 'patient' THEN 5
      ELSE 6
    END
  LIMIT 1
$function$;

-- Boolean helper for messages RLS so it never needs get_user_role(other_user)
CREATE OR REPLACE FUNCTION public.is_patient_to_patient_conversation(_conversation_id uuid, _sender_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT (
    (SELECT ur.role FROM public.user_roles ur WHERE ur.user_id = _sender_id
     ORDER BY CASE ur.role WHEN 'super_admin' THEN 1 WHEN 'admin' THEN 2 WHEN 'doctor' THEN 3 WHEN 'staff' THEN 4 WHEN 'patient' THEN 5 ELSE 6 END LIMIT 1)
    = 'patient'::public.app_role
  ) AND EXISTS (
    SELECT 1
    FROM public.conversation_participants cp2
    WHERE cp2.conversation_id = _conversation_id
      AND cp2.user_id <> _sender_id
      AND (SELECT ur2.role FROM public.user_roles ur2 WHERE ur2.user_id = cp2.user_id
           ORDER BY CASE ur2.role WHEN 'super_admin' THEN 1 WHEN 'admin' THEN 2 WHEN 'doctor' THEN 3 WHEN 'staff' THEN 4 WHEN 'patient' THEN 5 ELSE 6 END LIMIT 1)
          = 'patient'::public.app_role
  );
$function$;

REVOKE EXECUTE ON FUNCTION public.is_patient_to_patient_conversation(uuid, uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.is_patient_to_patient_conversation(uuid, uuid) TO authenticated, service_role;

DROP POLICY IF EXISTS "Users can send messages to their conversations (unlocked)" ON public.messages;
CREATE POLICY "Users can send messages to their conversations (unlocked)"
ON public.messages
FOR INSERT
TO authenticated
WITH CHECK (
  sender_id = auth.uid()
  AND (
    public.has_role(auth.uid(), 'super_admin'::public.app_role)
    OR (
      EXISTS (
        SELECT 1 FROM public.conversation_participants cp
        WHERE cp.conversation_id = messages.conversation_id AND cp.user_id = auth.uid()
      )
      AND EXISTS (
        SELECT 1 FROM public.conversations c
        WHERE c.id = messages.conversation_id AND COALESCE(c.is_locked, false) = false
      )
      AND NOT public.is_patient_to_patient_conversation(messages.conversation_id, auth.uid())
    )
  )
);

-- 4. Scope get_admin_practice_ids and get_staff_practice_ids
CREATE OR REPLACE FUNCTION public.get_admin_practice_ids(_user_id uuid)
RETURNS SETOF uuid
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT id
  FROM public.practices
  WHERE admin_id = _user_id
    AND (
      auth.role() = 'service_role'
      OR _user_id = auth.uid()
      OR public.has_role(auth.uid(), 'super_admin'::public.app_role)
    );
$function$;

CREATE OR REPLACE FUNCTION public.get_staff_practice_ids(_user_id uuid)
RETURNS SETOF uuid
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT practice_id
  FROM public.clinic_staff
  WHERE user_id = _user_id
    AND status = 'active'
    AND (
      auth.role() = 'service_role'
      OR _user_id = auth.uid()
      OR public.has_role(auth.uid(), 'super_admin'::public.app_role)
    );
$function$;

-- 5. Enforce entity access in finance RPCs
CREATE OR REPLACE FUNCTION public.finance_category_get_or_create(
  p_entity_type text,
  p_entity_id uuid,
  p_kind text,
  p_category_id uuid,
  p_category_name text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_kind text := nullif(btrim(coalesce(p_kind,'')), '');
  v_name text := nullif(btrim(coalesce(p_category_name,'')), '');
  v_id uuid := p_category_id;
  v_found uuid;
BEGIN
  IF auth.role() <> 'service_role' AND NOT public.can_access_entity(p_entity_type, p_entity_id) THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;
  IF v_kind IS NULL OR v_kind NOT IN ('income','expense','payroll') THEN
    RAISE EXCEPTION 'Invalid kind';
  END IF;
  IF v_id IS NOT NULL THEN
    SELECT c.id INTO v_found
    FROM public.finance_categories c
    WHERE c.id = v_id AND c.entity_type = p_entity_type AND c.entity_id = p_entity_id AND c.kind = v_kind
    LIMIT 1;
    IF v_found IS NULL THEN RAISE EXCEPTION 'Invalid category_id'; END IF;
    RETURN v_found;
  END IF;
  IF v_name IS NULL THEN RETURN NULL; END IF;
  SELECT c.id INTO v_found
  FROM public.finance_categories c
  WHERE c.entity_type = p_entity_type AND c.entity_id = p_entity_id AND c.kind = v_kind AND lower(c.name) = lower(v_name)
  LIMIT 1;
  IF v_found IS NOT NULL THEN RETURN v_found; END IF;
  INSERT INTO public.finance_categories(entity_type, entity_id, kind, name)
  VALUES (p_entity_type, p_entity_id, v_kind, v_name)
  ON CONFLICT (entity_type, entity_id, kind, lower(name)) DO UPDATE SET name = excluded.name
  RETURNING id INTO v_found;
  RETURN v_found;
END;
$function$;

CREATE OR REPLACE FUNCTION public.finance_entries_export(
  p_entity_type text,
  p_entity_id uuid,
  p_from_date date DEFAULT NULL::date,
  p_to_date date DEFAULT NULL::date
)
RETURNS TABLE(
  id uuid,
  occurred_at timestamp with time zone,
  entry_type text,
  amount_cents integer,
  currency text,
  description text,
  category_name text
)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.role() <> 'service_role' AND NOT public.can_access_entity(p_entity_type, p_entity_id) THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT e.id, e.occurred_at, e.entry_type, e.amount_cents, e.currency, e.description,
         COALESCE(c.name, 'Uncategorized')
  FROM public.finance_entries e
  LEFT JOIN public.finance_categories c ON c.id = e.category_id
  WHERE e.entity_type = p_entity_type
    AND e.entity_id = p_entity_id
    AND (p_from_date IS NULL OR e.occurred_at >= p_from_date::timestamptz)
    AND (p_to_date IS NULL OR e.occurred_at < (p_to_date + 1)::timestamptz)
  ORDER BY e.occurred_at DESC;
END;
$function$;

CREATE OR REPLACE FUNCTION public.finance_recurring_rule_deactivate(
  p_entity_type text,
  p_entity_id uuid,
  p_rule_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.role() <> 'service_role' AND NOT public.can_access_entity(p_entity_type, p_entity_id) THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;

  UPDATE public.finance_recurring_expenses
  SET is_active = false, updated_at = now()
  WHERE id = p_rule_id
    AND entity_type = p_entity_type
    AND entity_id = p_entity_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.finance_recurring_rule_upsert(
  p_entity_type text,
  p_entity_id uuid,
  p_rule_id uuid DEFAULT NULL::uuid,
  p_entry_type text DEFAULT 'expense'::text,
  p_category_id uuid DEFAULT NULL::uuid,
  p_category_name text DEFAULT NULL::text,
  p_amount_cents integer DEFAULT 0,
  p_currency text DEFAULT 'usd'::text,
  p_description text DEFAULT NULL::text,
  p_frequency text DEFAULT 'monthly'::text,
  p_weekday integer DEFAULT NULL::integer,
  p_day_of_month integer DEFAULT NULL::integer,
  p_month_of_year integer DEFAULT NULL::integer,
  p_autopost boolean DEFAULT false,
  p_notes text DEFAULT NULL::text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_cat_id uuid := p_category_id;
  v_id uuid;
BEGIN
  IF auth.role() <> 'service_role' AND NOT public.can_access_entity(p_entity_type, p_entity_id) THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;

  IF v_cat_id IS NULL AND p_category_name IS NOT NULL AND p_category_name <> '' THEN
    INSERT INTO public.finance_categories (entity_type, entity_id, kind, name)
    VALUES (p_entity_type, p_entity_id, p_entry_type, p_category_name)
    ON CONFLICT DO NOTHING
    RETURNING id INTO v_cat_id;
    IF v_cat_id IS NULL THEN
      SELECT id INTO v_cat_id FROM public.finance_categories
      WHERE entity_type = p_entity_type AND entity_id = p_entity_id AND name = p_category_name LIMIT 1;
    END IF;
  END IF;

  IF p_rule_id IS NOT NULL THEN
    UPDATE public.finance_recurring_expenses SET
      category_id = v_cat_id, amount_cents = p_amount_cents, currency = p_currency,
      description = p_description, frequency = p_frequency, weekday = p_weekday,
      day_of_month = p_day_of_month, month_of_year = p_month_of_year,
      autopost = p_autopost, notes = p_notes, updated_at = now()
    WHERE id = p_rule_id AND entity_type = p_entity_type AND entity_id = p_entity_id;
    RETURN p_rule_id;
  ELSE
    INSERT INTO public.finance_recurring_expenses (
      entity_type, entity_id, category_id, amount_cents, currency, description,
      frequency, weekday, day_of_month, month_of_year, autopost, notes
    ) VALUES (
      p_entity_type, p_entity_id, v_cat_id, p_amount_cents, p_currency, p_description,
      p_frequency, p_weekday, p_day_of_month, p_month_of_year, p_autopost, p_notes
    ) RETURNING id INTO v_id;
    RETURN v_id;
  END IF;
END;
$function$;

-- 6. Scope account_analytics, calculate_avg_response_time, check_and_award_achievements, get_doctor_referral_stats
CREATE OR REPLACE FUNCTION public.account_analytics(p_user_id uuid, p_days integer DEFAULT 30)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.role() <> 'service_role'
     AND p_user_id IS DISTINCT FROM auth.uid()
     AND NOT public.has_role(auth.uid(), 'super_admin'::public.app_role) THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'total_appointments', (SELECT count(*) FROM public.appointments WHERE patient_id = p_user_id),
    'appointments_in_range', (SELECT count(*) FROM public.appointments WHERE patient_id = p_user_id AND created_at >= now() - (p_days || ' days')::interval),
    'upcoming_appointments', (SELECT count(*) FROM public.appointments WHERE patient_id = p_user_id AND appointment_date >= CURRENT_DATE AND status NOT IN ('canceled'::public.appointment_status, 'no_show'::public.appointment_status)),
    'completed_appointments', (SELECT count(*) FROM public.appointments WHERE patient_id = p_user_id AND status = 'completed'::public.appointment_status),
    'total_prescriptions', (SELECT count(*) FROM public.prescriptions WHERE patient_id = p_user_id),
    'prescriptions_in_range', (SELECT count(*) FROM public.prescriptions WHERE patient_id = p_user_id AND created_at >= now() - (p_days || ' days')::interval),
    'total_records', (SELECT count(*) FROM public.medical_records WHERE patient_id = p_user_id),
    'total_treatment_plans', (SELECT count(*) FROM public.treatment_plans WHERE patient_id = p_user_id),
    'total_diagnoses', (SELECT count(*) FROM public.appointment_diagnoses WHERE patient_id = p_user_id),
    'days', p_days
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.calculate_avg_response_time(p_doctor_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  avg_hours INTEGER;
BEGIN
  IF auth.role() <> 'service_role'
     AND NOT public.has_role(auth.uid(), 'super_admin'::public.app_role)
     AND NOT EXISTS (
       SELECT 1 FROM public.doctors d
       WHERE d.id = p_doctor_id
         AND (d.user_id = auth.uid() OR (d.practice_id IS NOT NULL AND public.can_access_practice(d.practice_id)))
     ) THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;

  SELECT ROUND(AVG(EXTRACT(EPOCH FROM (a.updated_at - a.created_at)) / 3600))::INTEGER
  INTO avg_hours
  FROM public.appointments a
  WHERE a.doctor_id = p_doctor_id
    AND a.created_at >= CURRENT_DATE - INTERVAL '30 days'
    AND a.status != 'pending';

  RETURN COALESCE(avg_hours, 12);
END;
$function$;

CREATE OR REPLACE FUNCTION public.check_and_award_achievements(p_doctor_id uuid)
RETURNS TABLE(achievement_id uuid, title character varying, newly_earned boolean)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_total_appointments INTEGER;
  v_total_patients INTEGER;
  v_total_revenue NUMERIC;
  v_avg_rating NUMERIC;
  v_total_reviews INTEGER;
  v_achievement RECORD;
  v_existing RECORD;
BEGIN
  IF auth.role() <> 'service_role'
     AND NOT public.has_role(auth.uid(), 'super_admin'::public.app_role)
     AND NOT EXISTS (
       SELECT 1 FROM public.doctors d WHERE d.id = p_doctor_id AND d.user_id = auth.uid()
     ) THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;

  SELECT
    COUNT(DISTINCT CASE WHEN a.status IN ('completed', 'confirmed') THEN a.id END),
    COUNT(DISTINCT a.patient_id),
    COALESCE(SUM(CASE WHEN a.status IN ('completed', 'confirmed')
      THEN COALESCE(p.price, d.consultation_fee, 0) ELSE 0 END), 0),
    d.average_rating,
    d.num_reviews
  INTO
    v_total_appointments,
    v_total_patients,
    v_total_revenue,
    v_avg_rating,
    v_total_reviews
  FROM public.doctors d
  LEFT JOIN public.appointments a ON a.doctor_id = d.id
  LEFT JOIN public.procedures p ON a.procedure_id = p.id
  WHERE d.id = p_doctor_id
  GROUP BY d.id, d.average_rating, d.num_reviews;

  FOR v_achievement IN
    SELECT * FROM public.achievements WHERE is_active = true
  LOOP
    SELECT * INTO v_existing
    FROM public.user_achievements
    WHERE doctor_id = p_doctor_id AND user_achievements.achievement_id = v_achievement.id;

    IF v_existing.id IS NULL THEN
      IF (v_achievement.category = 'appointments' AND v_total_appointments >= v_achievement.requirement_value) OR
         (v_achievement.category = 'patients' AND v_total_patients >= v_achievement.requirement_value) OR
         (v_achievement.category = 'revenue' AND v_total_revenue >= v_achievement.requirement_value) OR
         (v_achievement.category = 'reviews' AND v_achievement.requirement_type = 'count' AND v_total_reviews >= v_achievement.requirement_value) OR
         (v_achievement.category = 'reviews' AND v_achievement.requirement_type = 'rating' AND v_avg_rating >= (v_achievement.requirement_value / 10.0))
      THEN
        INSERT INTO public.user_achievements (doctor_id, achievement_id, progress, is_claimed)
        VALUES (p_doctor_id, v_achievement.id, 100, false);

        RETURN QUERY SELECT v_achievement.id, v_achievement.title, true;
      END IF;
    ELSE
      RETURN QUERY SELECT v_achievement.id, v_achievement.title, false;
    END IF;
  END LOOP;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_doctor_referral_stats(p_doctor_id uuid)
RETURNS TABLE(
  total_sent bigint,
  total_received bigint,
  pending_sent bigint,
  pending_received bigint,
  completed bigint,
  rejected bigint,
  this_month_sent bigint,
  this_month_received bigint
)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.role() <> 'service_role'
     AND NOT public.has_role(auth.uid(), 'super_admin'::public.app_role)
     AND NOT EXISTS (
       SELECT 1 FROM public.doctors d
       WHERE d.id = p_doctor_id
         AND (d.user_id = auth.uid() OR (d.practice_id IS NOT NULL AND public.can_access_practice(d.practice_id)))
     ) THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    count(*) FILTER (WHERE r.referring_doctor_id = p_doctor_id OR r.referrer_entity_id = p_doctor_id) AS total_sent,
    count(*) FILTER (WHERE r.referred_doctor_id = p_doctor_id OR r.receiver_entity_id = p_doctor_id) AS total_received,
    count(*) FILTER (WHERE (r.referring_doctor_id = p_doctor_id OR r.referrer_entity_id = p_doctor_id) AND r.status IN ('pending','sent')) AS pending_sent,
    count(*) FILTER (WHERE (r.referred_doctor_id = p_doctor_id OR r.receiver_entity_id = p_doctor_id) AND r.status IN ('pending','sent')) AS pending_received,
    count(*) FILTER (WHERE r.status = 'completed' AND (r.referring_doctor_id = p_doctor_id OR r.referred_doctor_id = p_doctor_id OR r.referrer_entity_id = p_doctor_id OR r.receiver_entity_id = p_doctor_id)) AS completed,
    count(*) FILTER (WHERE r.status = 'rejected' AND (r.referring_doctor_id = p_doctor_id OR r.referred_doctor_id = p_doctor_id OR r.referrer_entity_id = p_doctor_id OR r.receiver_entity_id = p_doctor_id)) AS rejected,
    count(*) FILTER (WHERE (r.referring_doctor_id = p_doctor_id OR r.referrer_entity_id = p_doctor_id) AND r.created_at >= date_trunc('month', now())) AS this_month_sent,
    count(*) FILTER (WHERE (r.referred_doctor_id = p_doctor_id OR r.receiver_entity_id = p_doctor_id) AND r.created_at >= date_trunc('month', now())) AS this_month_received
  FROM public.referrals r
  WHERE r.referring_doctor_id = p_doctor_id
     OR r.referred_doctor_id = p_doctor_id
     OR r.referrer_entity_id = p_doctor_id
     OR r.receiver_entity_id = p_doctor_id;
END;
$function$;

-- 7. Restrict check_user_exists to authorized admins only (revoke anon)
CREATE OR REPLACE FUNCTION public.check_user_exists(p_email text, p_phone text DEFAULT NULL::text)
RETURNS TABLE(user_exists boolean, found_user_id uuid)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.role() <> 'service_role'
     AND NOT (
       public.has_role(auth.uid(), 'super_admin'::public.app_role)
       OR public.has_role(auth.uid(), 'admin'::public.app_role)
       OR public.has_role(auth.uid(), 'clinic_admin'::public.app_role)
       OR public.has_role(auth.uid(), 'pharmacy_admin'::public.app_role)
       OR public.has_role(auth.uid(), 'lab_admin'::public.app_role)
       OR public.has_role(auth.uid(), 'imaging_admin'::public.app_role)
       OR EXISTS (SELECT 1 FROM public.practices p WHERE p.admin_id = auth.uid())
     ) THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    TRUE AS user_exists,
    p.user_id AS found_user_id
  FROM public.profiles p
  WHERE
    (p_email IS NOT NULL AND LOWER(p.email) = LOWER(p_email))
    OR (p_phone IS NOT NULL AND p.phone = p_phone)
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN QUERY SELECT FALSE, NULL::UUID;
  END IF;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.check_user_exists(text, text) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.check_user_exists(text, text) TO authenticated, service_role;

-- 8. Bind book_appointment targets to caller authority
CREATE OR REPLACE FUNCTION public.book_appointment(
  doctor_id uuid,
  patient_id uuid,
  practice_id uuid,
  appointment_date date,
  start_time time without time zone,
  end_time time without time zone,
  notes text DEFAULT NULL::text,
  payment_intent_id text DEFAULT NULL::text
)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  slot_validation JSON;
  new_appointment_id UUID;
  v_authorized boolean := false;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN json_build_object('success', false, 'error', 'Authentication required');
  END IF;

  IF auth.uid() = book_appointment.patient_id
     OR public.has_role(auth.uid(), 'super_admin'::public.app_role)
     OR public.has_role(auth.uid(), 'admin'::public.app_role) THEN
    v_authorized := true;
  ELSIF EXISTS (
    SELECT 1 FROM public.doctors d
    WHERE d.id = book_appointment.doctor_id
      AND d.user_id = auth.uid()
      AND (
        book_appointment.practice_id IS NULL
        OR d.practice_id = book_appointment.practice_id
        OR EXISTS (
          SELECT 1 FROM public.clinic_staff cs
          WHERE cs.practice_id = book_appointment.practice_id
            AND cs.user_id = auth.uid()
            AND cs.status = 'active'
        )
      )
  ) THEN
    v_authorized := true;
  ELSIF book_appointment.practice_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.clinic_staff cs
    WHERE cs.practice_id = book_appointment.practice_id
      AND cs.user_id = auth.uid()
      AND cs.status = 'active'
      AND cs.can_book_appointments = true
  ) THEN
    v_authorized := true;
  END IF;

  IF NOT v_authorized THEN
    RETURN json_build_object('success', false, 'error', 'Unauthorized: cannot book appointments for other users');
  END IF;

  SELECT public.validate_appointment_slot(book_appointment.doctor_id, book_appointment.appointment_date, book_appointment.start_time, book_appointment.end_time)
  INTO slot_validation;

  IF NOT (slot_validation->>'available')::BOOLEAN THEN
    RETURN json_build_object('success', false, 'error', slot_validation->>'message');
  END IF;

  INSERT INTO public.appointments (doctor_id, patient_id, practice_id, appointment_date, start_time, end_time, notes, status)
  VALUES (book_appointment.doctor_id, book_appointment.patient_id, book_appointment.practice_id, book_appointment.appointment_date, book_appointment.start_time, book_appointment.end_time, book_appointment.notes, 'pending')
  RETURNING id INTO new_appointment_id;

  RETURN json_build_object('success', true, 'appointment_id', new_appointment_id);
END;
$function$;

-- 9. Require authorized relationship in create_direct_conversation
CREATE OR REPLACE FUNCTION public.create_direct_conversation(target_user_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  caller uuid := auth.uid();
  caller_role public.app_role;
  target_role public.app_role;
  conv_id uuid;
  v_allowed boolean := false;
BEGIN
  IF caller IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
  END IF;
  IF target_user_id IS NULL THEN
    RAISE EXCEPTION 'target_user_id is required';
  END IF;
  IF target_user_id = caller THEN
    RAISE EXCEPTION 'Cannot create a direct conversation with yourself';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.user_id = target_user_id) THEN
    RAISE EXCEPTION 'Target user not found' USING ERRCODE = 'P0002';
  END IF;

  SELECT ur.role INTO caller_role FROM public.user_roles ur WHERE ur.user_id = caller
  ORDER BY CASE ur.role WHEN 'super_admin' THEN 1 WHEN 'admin' THEN 2 WHEN 'doctor' THEN 3 WHEN 'staff' THEN 4 WHEN 'patient' THEN 5 ELSE 6 END LIMIT 1;

  SELECT ur.role INTO target_role FROM public.user_roles ur WHERE ur.user_id = target_user_id
  ORDER BY CASE ur.role WHEN 'super_admin' THEN 1 WHEN 'admin' THEN 2 WHEN 'doctor' THEN 3 WHEN 'staff' THEN 4 WHEN 'patient' THEN 5 ELSE 6 END LIMIT 1;

  IF caller_role = 'patient'::public.app_role AND target_role = 'patient'::public.app_role THEN
    RAISE EXCEPTION 'Patients cannot message other patients' USING ERRCODE = '42501';
  END IF;

  -- Check if existing direct conversation already exists
  SELECT c.id INTO conv_id
  FROM public.conversations c
  JOIN public.conversation_participants me ON me.conversation_id = c.id AND me.user_id = caller
  JOIN public.conversation_participants them ON them.conversation_id = c.id AND them.user_id = target_user_id
  WHERE c.type = 'direct'
    AND coalesce(c.context_type, (c.metadata->>'context_type')) IS NULL
    AND (SELECT count(*) FROM public.conversation_participants cp WHERE cp.conversation_id = c.id) = 2
  LIMIT 1;

  IF conv_id IS NOT NULL THEN
    RETURN conv_id;
  END IF;

  -- Verify authorized healthcare or organizational relationship before creating a new conversation
  v_allowed :=
    public.has_role(caller, 'super_admin'::public.app_role)
    OR public.has_role(caller, 'admin'::public.app_role)
    -- Target is a public/verified healthcare provider or facility admin
    OR EXISTS (SELECT 1 FROM public.doctors d WHERE d.user_id = target_user_id AND (d.is_public_profile = true OR d.verified = true))
    OR EXISTS (SELECT 1 FROM public.practices p WHERE p.admin_id = target_user_id AND p.verified = true)
    OR EXISTS (SELECT 1 FROM public.pharmacies ph WHERE ph.admin_id = target_user_id AND ph.verified = true)
    OR EXISTS (SELECT 1 FROM public.lab_centers lc WHERE lc.admin_id = target_user_id AND lc.is_verified = true)
    OR EXISTS (SELECT 1 FROM public.imaging_centers ic WHERE ic.admin_id = target_user_id AND ic.is_verified = true)
    -- Explicit messaging permission
    OR public.can_send_message(caller, target_user_id)
    -- Shared appointment between caller and target
    OR EXISTS (
      SELECT 1 FROM public.appointments a
      JOIN public.doctors d ON d.id = a.doctor_id
      WHERE (a.patient_id = caller AND d.user_id = target_user_id)
         OR (a.patient_id = target_user_id AND d.user_id = caller)
    )
    -- Doctor-patient relationship
    OR EXISTS (
      SELECT 1 FROM public.doctor_patients dp
      JOIN public.doctors d ON d.id = dp.doctor_id
      WHERE (d.user_id = caller AND dp.patient_id = target_user_id)
         OR (d.user_id = target_user_id AND dp.patient_id = caller)
    )
    -- Shared practice membership (admin, staff, or doctor)
    OR EXISTS (
      SELECT 1 FROM public.clinic_staff cs1
      JOIN public.clinic_staff cs2 ON cs2.practice_id = cs1.practice_id
      WHERE cs1.user_id = caller AND cs2.user_id = target_user_id
        AND cs1.status = 'active' AND cs2.status = 'active'
    )
    OR EXISTS (
      SELECT 1 FROM public.practices p
      WHERE (p.admin_id = caller AND (
              EXISTS (SELECT 1 FROM public.clinic_staff cs WHERE cs.practice_id = p.id AND cs.user_id = target_user_id AND cs.status = 'active')
              OR EXISTS (SELECT 1 FROM public.doctors d WHERE d.practice_id = p.id AND d.user_id = target_user_id)
            ))
         OR (p.admin_id = target_user_id AND (
              EXISTS (SELECT 1 FROM public.clinic_staff cs WHERE cs.practice_id = p.id AND cs.user_id = caller AND cs.status = 'active')
              OR EXISTS (SELECT 1 FROM public.doctors d WHERE d.practice_id = p.id AND d.user_id = caller)
            ))
    );

  IF NOT v_allowed THEN
    RAISE EXCEPTION 'Unauthorized: no care or organization relationship with target user' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.conversations (type, created_by, metadata)
  VALUES ('direct', caller, '{}'::jsonb)
  RETURNING id INTO conv_id;

  INSERT INTO public.conversation_participants (conversation_id, user_id, role)
  VALUES
    (conv_id, caller, 'admin'),
    (conv_id, target_user_id, 'member');

  RETURN conv_id;
END;
$function$;

-- 10. Bind create_clinic_lab_order and create_clinic_imaging_order to doctor's clinic and patient relationship
CREATE OR REPLACE FUNCTION public.create_clinic_lab_order(
  p_clinic_id uuid,
  p_patient_id uuid,
  p_test_type character varying,
  p_test_name character varying,
  p_test_code character varying DEFAULT NULL::character varying,
  p_priority character varying DEFAULT 'routine'::character varying,
  p_clinical_notes text DEFAULT NULL::text,
  p_diagnosis_codes text[] DEFAULT NULL::text[],
  p_appointment_id uuid DEFAULT NULL::uuid
)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_doctor_id UUID;
  v_doctor_practice_id UUID;
  v_department_id UUID;
  v_order_id UUID;
BEGIN
  SELECT id, practice_id INTO v_doctor_id, v_doctor_practice_id
  FROM public.doctors WHERE user_id = auth.uid();

  IF v_doctor_id IS NULL THEN
    RETURN json_build_object('success', false, 'error', 'Only doctors can create lab orders');
  END IF;

  -- Verify doctor belongs to this clinic
  IF v_doctor_practice_id IS DISTINCT FROM p_clinic_id
     AND NOT EXISTS (SELECT 1 FROM public.practices p WHERE p.id = p_clinic_id AND p.admin_id = auth.uid())
     AND NOT EXISTS (SELECT 1 FROM public.clinic_staff cs WHERE cs.practice_id = p_clinic_id AND cs.user_id = auth.uid() AND cs.status = 'active')
     AND NOT EXISTS (SELECT 1 FROM public.practice_staff ps WHERE ps.practice_id = p_clinic_id AND ps.user_id = auth.uid()) THEN
    RETURN json_build_object('success', false, 'error', 'Unauthorized: doctor does not belong to this clinic');
  END IF;

  -- Verify doctor has a care relationship with this patient
  IF NOT EXISTS (SELECT 1 FROM public.appointments a WHERE a.doctor_id = v_doctor_id AND a.patient_id = p_patient_id)
     AND NOT EXISTS (SELECT 1 FROM public.doctor_patients dp WHERE dp.doctor_id = v_doctor_id AND (dp.patient_id = p_patient_id OR dp.id = p_patient_id)) THEN
    RETURN json_build_object('success', false, 'error', 'Unauthorized: patient is not under your care');
  END IF;

  IF p_appointment_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.appointments a WHERE a.id = p_appointment_id AND a.doctor_id = v_doctor_id AND a.patient_id = p_patient_id
  ) THEN
    RETURN json_build_object('success', false, 'error', 'Invalid appointment for this doctor and patient');
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.practices WHERE id = p_clinic_id AND has_lab_service = true) THEN
    RETURN json_build_object('success', false, 'error', 'This clinic does not have lab services enabled');
  END IF;

  SELECT id INTO v_department_id
  FROM public.clinic_departments
  WHERE clinic_id = p_clinic_id AND name = 'lab' AND status = 'active';

  INSERT INTO public.clinic_lab_orders (
    clinic_id, department_id, doctor_id, patient_id, appointment_id,
    test_type, test_name, test_code, priority, clinical_notes, diagnosis_codes
  ) VALUES (
    p_clinic_id, v_department_id, v_doctor_id, p_patient_id, p_appointment_id,
    p_test_type, p_test_name, p_test_code, p_priority, p_clinical_notes, p_diagnosis_codes
  ) RETURNING id INTO v_order_id;

  RETURN json_build_object('success', true, 'order_id', v_order_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.create_clinic_imaging_order(
  p_clinic_id uuid,
  p_patient_id uuid,
  p_modality character varying,
  p_exam_name character varying,
  p_body_part character varying DEFAULT NULL::character varying,
  p_priority character varying DEFAULT 'routine'::character varying,
  p_clinical_notes text DEFAULT NULL::text,
  p_diagnosis_codes text[] DEFAULT NULL::text[],
  p_appointment_id uuid DEFAULT NULL::uuid
)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_doctor_id UUID;
  v_doctor_practice_id UUID;
  v_department_id UUID;
  v_order_id UUID;
BEGIN
  SELECT id, practice_id INTO v_doctor_id, v_doctor_practice_id
  FROM public.doctors WHERE user_id = auth.uid();

  IF v_doctor_id IS NULL THEN
    RETURN json_build_object('success', false, 'error', 'Only doctors can create imaging orders');
  END IF;

  -- Verify doctor belongs to this clinic
  IF v_doctor_practice_id IS DISTINCT FROM p_clinic_id
     AND NOT EXISTS (SELECT 1 FROM public.practices p WHERE p.id = p_clinic_id AND p.admin_id = auth.uid())
     AND NOT EXISTS (SELECT 1 FROM public.clinic_staff cs WHERE cs.practice_id = p_clinic_id AND cs.user_id = auth.uid() AND cs.status = 'active')
     AND NOT EXISTS (SELECT 1 FROM public.practice_staff ps WHERE ps.practice_id = p_clinic_id AND ps.user_id = auth.uid()) THEN
    RETURN json_build_object('success', false, 'error', 'Unauthorized: doctor does not belong to this clinic');
  END IF;

  -- Verify doctor has a care relationship with this patient
  IF NOT EXISTS (SELECT 1 FROM public.appointments a WHERE a.doctor_id = v_doctor_id AND a.patient_id = p_patient_id)
     AND NOT EXISTS (SELECT 1 FROM public.doctor_patients dp WHERE dp.doctor_id = v_doctor_id AND (dp.patient_id = p_patient_id OR dp.id = p_patient_id)) THEN
    RETURN json_build_object('success', false, 'error', 'Unauthorized: patient is not under your care');
  END IF;

  IF p_appointment_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.appointments a WHERE a.id = p_appointment_id AND a.doctor_id = v_doctor_id AND a.patient_id = p_patient_id
  ) THEN
    RETURN json_build_object('success', false, 'error', 'Invalid appointment for this doctor and patient');
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.practices WHERE id = p_clinic_id AND has_imaging_service = true) THEN
    RETURN json_build_object('success', false, 'error', 'This clinic does not have imaging services enabled');
  END IF;

  SELECT id INTO v_department_id
  FROM public.clinic_departments
  WHERE clinic_id = p_clinic_id AND name = 'imaging' AND status = 'active';

  INSERT INTO public.clinic_imaging_orders (
    clinic_id, department_id, doctor_id, patient_id, appointment_id,
    modality, exam_name, body_part, priority, clinical_notes, diagnosis_codes
  ) VALUES (
    p_clinic_id, v_department_id, v_doctor_id, p_patient_id, p_appointment_id,
    p_modality, p_exam_name, p_body_part, p_priority, p_clinical_notes, p_diagnosis_codes
  ) RETURNING id INTO v_order_id;

  RETURN json_build_object('success', true, 'order_id', v_order_id);
END;
$function$;

-- 11. Bind _doctor_id to _resolved_practice_id in both get_document_branding_v2 overloads
CREATE OR REPLACE FUNCTION public.get_document_branding_v2(
  _practice_id uuid DEFAULT NULL::uuid,
  _doctor_id uuid DEFAULT NULL::uuid,
  _branch_id uuid DEFAULT NULL::uuid,
  _lang text DEFAULT 'en'::text
)
RETURNS TABLE(
  practice_id uuid, practice_name text, logo_url text, color_index integer,
  branch_id uuid, branch_name text, address text, phone text, email text,
  doctor_id uuid, doctor_name text, doctor_specialty text, doctor_license text, doctor_photo_url text
)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  _uid uuid := auth.uid();
  _resolved_practice_id uuid := _practice_id;
  _doctor_user_id uuid;
  _doctor_practice_id uuid;
  _doctor_location_id uuid;
  _doctor_belongs_to_practice boolean := true;
  _allowed boolean := false;
  _language text := lower(left(coalesce(_lang, 'en'), 2));
BEGIN
  IF _uid IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;

  IF _doctor_id IS NOT NULL THEN
    SELECT d.user_id, d.practice_id, d.practice_location_id
      INTO _doctor_user_id, _doctor_practice_id, _doctor_location_id
    FROM public.doctors d
    WHERE d.id = _doctor_id;

    _resolved_practice_id := coalesce(
      _practice_id,
      _doctor_practice_id,
      (SELECT cs.practice_id FROM public.clinic_staff cs WHERE cs.user_id = _doctor_user_id AND cs.status = 'active' ORDER BY cs.created_at DESC NULLS LAST, cs.id LIMIT 1),
      (SELECT pjr.practice_id FROM public.practice_join_requests pjr WHERE pjr.doctor_id = _doctor_id AND pjr.status = 'accepted' ORDER BY pjr.reviewed_at DESC NULLS LAST, pjr.id LIMIT 1),
      (SELECT ps.practice_id FROM public.practice_staff ps WHERE ps.user_id = _doctor_user_id ORDER BY ps.created_at DESC NULLS LAST, ps.id LIMIT 1)
    );

    IF _resolved_practice_id IS NOT NULL THEN
      _doctor_belongs_to_practice :=
        _doctor_practice_id = _resolved_practice_id
        OR EXISTS (SELECT 1 FROM public.clinic_staff cs WHERE cs.practice_id = _resolved_practice_id AND cs.user_id = _doctor_user_id AND cs.status = 'active')
        OR EXISTS (SELECT 1 FROM public.practice_join_requests pjr WHERE pjr.practice_id = _resolved_practice_id AND pjr.doctor_id = _doctor_id AND pjr.status = 'accepted')
        OR EXISTS (SELECT 1 FROM public.practice_staff ps WHERE ps.practice_id = _resolved_practice_id AND ps.user_id = _doctor_user_id);
    END IF;
  END IF;

  IF _resolved_practice_id IS NULL THEN
    _allowed := _doctor_user_id = _uid OR public.has_role(_uid, 'super_admin'::public.app_role);
  ELSE
    _allowed :=
      _doctor_user_id = _uid
      OR public.has_role(_uid, 'super_admin'::public.app_role)
      OR (
        _doctor_belongs_to_practice
        AND (
          EXISTS (SELECT 1 FROM public.practices p WHERE p.id = _resolved_practice_id AND p.admin_id = _uid)
          OR EXISTS (SELECT 1 FROM public.clinic_staff cs WHERE cs.practice_id = _resolved_practice_id AND cs.user_id = _uid AND cs.status = 'active')
          OR EXISTS (SELECT 1 FROM public.practice_staff ps WHERE ps.practice_id = _resolved_practice_id AND ps.user_id = _uid)
        )
      )
      OR EXISTS (
        SELECT 1 FROM public.appointments a
        WHERE a.practice_id = _resolved_practice_id
          AND (_doctor_id IS NULL OR a.doctor_id = _doctor_id)
          AND a.patient_id = _uid
      );
  END IF;

  IF NOT _allowed THEN
    RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  WITH selected_branch AS (
    SELECT pl.*
    FROM public.practice_locations pl
    WHERE pl.practice_id = _resolved_practice_id
    ORDER BY
      (pl.id = coalesce(_branch_id, _doctor_location_id)) DESC,
      pl.is_primary DESC NULLS LAST,
      pl.created_at ASC,
      pl.id ASC
    LIMIT 1
  )
  SELECT
    p.id, p.name::text,
    coalesce(nullif(es.payload->'branding'->>'logo_url', ''), nullif(p.logo_url, '')),
    coalesce((es.payload->'branding'->>'colorIndex')::integer, 0),
    sb.id,
    coalesce(CASE _language WHEN 'ru' THEN nullif(sb.name_ru, '') WHEN 'uz' THEN nullif(sb.name_uz, '') WHEN 'en' THEN nullif(sb.name_en, '') WHEN 'ar' THEN nullif(sb.name_ar, '') END, nullif(sb.name, ''), p.name)::text,
    coalesce(CASE _language WHEN 'ru' THEN nullif(sb.address_ru, '') WHEN 'uz' THEN nullif(sb.address_uz, '') WHEN 'en' THEN nullif(sb.address_en, '') WHEN 'ar' THEN nullif(sb.address_ar, '') END, nullif(sb.address, ''), p.address)::text,
    coalesce(nullif(sb.phone, ''), p.phone)::text,
    coalesce(nullif(sb.email, ''), p.email)::text,
    d.id, pr.full_name::text,
    coalesce(CASE _language WHEN 'ru' THEN nullif(d.specialty_ru, '') WHEN 'uz' THEN nullif(d.specialty_uz, '') WHEN 'en' THEN nullif(d.specialty_en, '') WHEN 'ar' THEN nullif(d.specialty_ar, '') END, d.specialty)::text,
    d.license_number::text,
    coalesce(nullif(pr.avatar_url, ''), nullif(d.logo_url, ''))::text
  FROM (SELECT 1) seed
  LEFT JOIN public.practices p ON p.id = _resolved_practice_id
  LEFT JOIN public.entity_settings es ON es.entity_id = p.id AND es.entity_type = 'practice'
  LEFT JOIN selected_branch sb ON true
  LEFT JOIN public.doctors d ON d.id = _doctor_id
  LEFT JOIN public.profiles pr ON pr.user_id = d.user_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_document_branding_v2(
  _practice_id uuid DEFAULT NULL::uuid,
  _doctor_id uuid DEFAULT NULL::uuid,
  _branch_id uuid DEFAULT NULL::uuid,
  _lang text DEFAULT 'en'::text,
  _requesting_user_id uuid DEFAULT NULL::uuid
)
RETURNS TABLE(
  practice_id uuid, practice_name text, logo_url text, color_index integer,
  branch_id uuid, branch_name text, address text, phone text, email text,
  doctor_id uuid, doctor_name text, doctor_specialty text, doctor_license text, doctor_photo_url text
)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  _uid uuid := CASE WHEN auth.role() = 'service_role' THEN coalesce(auth.uid(), _requesting_user_id) ELSE auth.uid() END;
  _resolved_practice_id uuid := _practice_id;
  _doctor_user_id uuid;
  _doctor_practice_id uuid;
  _doctor_location_id uuid;
  _doctor_belongs_to_practice boolean := true;
  _allowed boolean := false;
  _language text := lower(left(coalesce(_lang, 'en'), 2));
BEGIN
  IF _uid IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;

  IF _doctor_id IS NOT NULL THEN
    SELECT d.user_id, d.practice_id, d.practice_location_id
      INTO _doctor_user_id, _doctor_practice_id, _doctor_location_id
    FROM public.doctors d WHERE d.id = _doctor_id;

    _resolved_practice_id := coalesce(
      _practice_id,
      _doctor_practice_id,
      (SELECT cs.practice_id FROM public.clinic_staff cs WHERE cs.user_id = _doctor_user_id AND cs.status = 'active' ORDER BY cs.created_at DESC NULLS LAST, cs.id LIMIT 1),
      (SELECT pjr.practice_id FROM public.practice_join_requests pjr WHERE pjr.doctor_id = _doctor_id AND pjr.status = 'accepted' ORDER BY pjr.reviewed_at DESC NULLS LAST, pjr.id LIMIT 1),
      (SELECT ps.practice_id FROM public.practice_staff ps WHERE ps.user_id = _doctor_user_id ORDER BY ps.created_at DESC NULLS LAST, ps.id LIMIT 1)
    );

    IF _resolved_practice_id IS NOT NULL THEN
      _doctor_belongs_to_practice :=
        _doctor_practice_id = _resolved_practice_id
        OR EXISTS (SELECT 1 FROM public.clinic_staff cs WHERE cs.practice_id = _resolved_practice_id AND cs.user_id = _doctor_user_id AND cs.status = 'active')
        OR EXISTS (SELECT 1 FROM public.practice_join_requests pjr WHERE pjr.practice_id = _resolved_practice_id AND pjr.doctor_id = _doctor_id AND pjr.status = 'accepted')
        OR EXISTS (SELECT 1 FROM public.practice_staff ps WHERE ps.practice_id = _resolved_practice_id AND ps.user_id = _doctor_user_id);
    END IF;
  END IF;

  IF _resolved_practice_id IS NULL THEN
    _allowed := _doctor_user_id = _uid OR public.has_role(_uid, 'super_admin'::public.app_role);
  ELSE
    _allowed :=
      _doctor_user_id = _uid
      OR public.has_role(_uid, 'super_admin'::public.app_role)
      OR (
        _doctor_belongs_to_practice
        AND (
          EXISTS (SELECT 1 FROM public.practices p WHERE p.id = _resolved_practice_id AND p.admin_id = _uid)
          OR EXISTS (SELECT 1 FROM public.clinic_staff cs WHERE cs.practice_id = _resolved_practice_id AND cs.user_id = _uid AND cs.status = 'active')
          OR EXISTS (SELECT 1 FROM public.practice_staff ps WHERE ps.practice_id = _resolved_practice_id AND ps.user_id = _uid)
        )
      )
      OR EXISTS (
        SELECT 1 FROM public.appointments a
        WHERE a.practice_id = _resolved_practice_id
          AND (_doctor_id IS NULL OR a.doctor_id = _doctor_id)
          AND a.patient_id = _uid
      );
  END IF;

  IF NOT _allowed THEN
    RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  WITH selected_branch AS (
    SELECT pl.* FROM public.practice_locations pl
    WHERE pl.practice_id = _resolved_practice_id
    ORDER BY (pl.id = coalesce(_branch_id, _doctor_location_id)) DESC, pl.is_primary DESC NULLS LAST, pl.created_at ASC, pl.id ASC LIMIT 1
  )
  SELECT p.id, p.name::text,
    coalesce(nullif(es.payload->'branding'->>'logo_url', ''), nullif(p.logo_url, '')),
    coalesce((es.payload->'branding'->>'colorIndex')::integer, 0),
    sb.id,
    coalesce(CASE _language WHEN 'ru' THEN nullif(sb.name_ru, '') WHEN 'uz' THEN nullif(sb.name_uz, '') WHEN 'en' THEN nullif(sb.name_en, '') WHEN 'ar' THEN nullif(sb.name_ar, '') END, nullif(sb.name, ''), p.name)::text,
    coalesce(CASE _language WHEN 'ru' THEN nullif(sb.address_ru, '') WHEN 'uz' THEN nullif(sb.address_uz, '') WHEN 'en' THEN nullif(sb.address_en, '') WHEN 'ar' THEN nullif(sb.address_ar, '') END, nullif(sb.address, ''), p.address)::text,
    coalesce(nullif(sb.phone, ''), p.phone)::text,
    coalesce(nullif(sb.email, ''), p.email)::text,
    d.id, pr.full_name::text,
    coalesce(CASE _language WHEN 'ru' THEN nullif(d.specialty_ru, '') WHEN 'uz' THEN nullif(d.specialty_uz, '') WHEN 'en' THEN nullif(d.specialty_en, '') WHEN 'ar' THEN nullif(d.specialty_ar, '') END, d.specialty)::text,
    d.license_number::text,
    coalesce(nullif(pr.avatar_url, ''), nullif(d.logo_url, ''))::text
  FROM (SELECT 1) seed
  LEFT JOIN public.practices p ON p.id = _resolved_practice_id
  LEFT JOIN public.entity_settings es ON es.entity_id = p.id AND es.entity_type = 'practice'
  LEFT JOIN selected_branch sb ON true
  LEFT JOIN public.doctors d ON d.id = _doctor_id
  LEFT JOIN public.profiles pr ON pr.user_id = d.user_id;
END;
$function$;

-- 12. Prevent pharmacy and practice admins from self-verifying
CREATE OR REPLACE FUNCTION public.guard_entity_verified_column()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.role() = 'service_role'
     OR public.has_role(auth.uid(), 'super_admin'::public.app_role)
     OR public.has_role(auth.uid(), 'admin'::public.app_role) THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    NEW.verified := false;
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' AND NEW.verified IS DISTINCT FROM OLD.verified THEN
    RAISE EXCEPTION 'Only platform administrators can change verification status' USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_guard_pharmacies_verified ON public.pharmacies;
CREATE TRIGGER trg_guard_pharmacies_verified
  BEFORE INSERT OR UPDATE ON public.pharmacies
  FOR EACH ROW EXECUTE FUNCTION public.guard_entity_verified_column();

DROP TRIGGER IF EXISTS trg_guard_practices_verified ON public.practices;
CREATE TRIGGER trg_guard_practices_verified
  BEFORE INSERT OR UPDATE ON public.practices
  FOR EACH ROW EXECUTE FUNCTION public.guard_entity_verified_column();

-- 13. Protect platform billing_invoices from client-side payment status tampering
CREATE OR REPLACE FUNCTION public.guard_platform_billing_invoice()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.role() = 'service_role'
     OR public.has_role(auth.uid(), 'super_admin'::public.app_role) THEN
    RETURN NEW;
  END IF;

  -- Platform/subscription invoices (no patient_id or synced from Stripe) cannot have payment totals/status edited by practice admins
  IF OLD.stripe_invoice_id IS NOT NULL OR OLD.patient_id IS NULL THEN
    IF NEW.status IS DISTINCT FROM OLD.status
       OR NEW.amount_paid_cents IS DISTINCT FROM OLD.amount_paid_cents
       OR NEW.amount_remaining_cents IS DISTINCT FROM OLD.amount_remaining_cents
       OR NEW.amount_due_cents IS DISTINCT FROM OLD.amount_due_cents
       OR NEW.paid_at IS DISTINCT FROM OLD.paid_at THEN
      RAISE EXCEPTION 'Cannot directly modify platform invoice payment status' USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_guard_platform_billing_invoice ON public.billing_invoices;
CREATE TRIGGER trg_guard_platform_billing_invoice
  BEFORE UPDATE ON public.billing_invoices
  FOR EACH ROW EXECUTE FUNCTION public.guard_platform_billing_invoice();

-- 14. Protect billing_transactions from direct client paid_cents / completed status tampering
CREATE OR REPLACE FUNCTION public.guard_billing_transaction_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.role() = 'service_role'
     OR public.has_role(auth.uid(), 'super_admin'::public.app_role) THEN
    RETURN NEW;
  END IF;

  IF NEW.paid_cents IS DISTINCT FROM OLD.paid_cents
     OR (NEW.status IN ('paid', 'completed') AND OLD.status IS DISTINCT FROM NEW.status) THEN
    RAISE EXCEPTION 'Cannot directly mark billing transaction as paid' USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_guard_billing_transaction_update ON public.billing_transactions;
CREATE TRIGGER trg_guard_billing_transaction_update
  BEFORE UPDATE ON public.billing_transactions
  FOR EACH ROW EXECUTE FUNCTION public.guard_billing_transaction_update();

-- 15. Lock down payment_holds insert and require provider payment id on capture
DROP POLICY IF EXISTS "Users can create their own payment holds" ON public.payment_holds;
CREATE POLICY "Users can create their own payment holds"
ON public.payment_holds
FOR INSERT
TO authenticated
WITH CHECK (
  user_id = auth.uid()
  AND status = 'pending'
  AND provider_payment_id IS NULL
  AND provider_hold_id IS NULL
);

CREATE OR REPLACE FUNCTION public.capture_payment_hold(p_hold_id uuid)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_hold RECORD;
  v_transaction_id UUID;
BEGIN
  SELECT ph.*, a.doctor_id, a.practice_id INTO v_hold
  FROM public.payment_holds ph
  JOIN public.appointments a ON a.id = ph.appointment_id
  WHERE ph.id = p_hold_id AND ph.status = 'held';

  IF NOT FOUND THEN
    RETURN json_build_object('success', false, 'error', 'Hold not found or not in held status');
  END IF;

  -- Require a verified payment provider hold/payment reference before capturing
  IF v_hold.provider_payment_id IS NULL AND v_hold.provider_hold_id IS NULL THEN
    RETURN json_build_object('success', false, 'error', 'Payment hold is not backed by a verified payment provider transaction');
  END IF;

  IF auth.role() <> 'service_role'
     AND NOT EXISTS (SELECT 1 FROM public.doctors d WHERE d.id = v_hold.doctor_id AND d.user_id = auth.uid())
     AND NOT public.has_role(auth.uid(), 'admin'::public.app_role)
     AND NOT public.has_role(auth.uid(), 'super_admin'::public.app_role) THEN
    RETURN json_build_object('success', false, 'error', 'Unauthorized');
  END IF;

  UPDATE public.payment_holds
  SET status = 'captured', captured_at = NOW(), updated_at = NOW()
  WHERE id = p_hold_id;

  INSERT INTO public.billing_transactions (user_id, practice_id, appointment_id, payment_hold_id, amount, currency, transaction_type, status, description)
  VALUES (v_hold.user_id, v_hold.practice_id, v_hold.appointment_id, p_hold_id, v_hold.amount, v_hold.currency, 'hold_capture', 'completed', 'Payment captured for completed appointment')
  RETURNING id INTO v_transaction_id;

  RETURN json_build_object('success', true, 'transaction_id', v_transaction_id);
END;
$function$;

-- 16. Tighten bed_assignments insert policy
DROP POLICY IF EXISTS "bed_assignments_insert" ON public.bed_assignments;
CREATE POLICY "bed_assignments_insert"
ON public.bed_assignments
FOR INSERT
TO authenticated
WITH CHECK (
  assigned_by = auth.uid()
  AND practice_id IN (
    SELECT practices.id FROM public.practices WHERE practices.admin_id = auth.uid()
    UNION
    SELECT clinic_staff.practice_id FROM public.clinic_staff
    WHERE clinic_staff.user_id = auth.uid()
      AND clinic_staff.status = 'active'
      AND clinic_staff.staff_role = ANY (ARRAY['clinic_admin'::text, 'manager'::text, 'receptionist'::text, 'nurse'::text])
    UNION
    SELECT doctors.practice_id FROM public.doctors WHERE doctors.user_id = auth.uid() AND doctors.practice_id IS NOT NULL
  )
  AND EXISTS (
    SELECT 1 FROM public.clinic_beds b
    JOIN public.clinic_rooms r ON r.id = b.room_id
    WHERE b.id = bed_assignments.bed_id
      AND r.practice_id = bed_assignments.practice_id
  )
);

-- 17. Prevent patients from setting appointment status to completed
DROP POLICY IF EXISTS "Patients can update their own pending appointments" ON public.appointments;
CREATE POLICY "Patients can update their own pending appointments"
ON public.appointments
FOR UPDATE
TO authenticated
USING (
  auth.uid() = patient_id
  AND status = ANY (ARRAY['pending'::public.appointment_status, 'confirmed'::public.appointment_status])
)
WITH CHECK (
  auth.uid() = patient_id
  AND status = ANY (ARRAY['pending'::public.appointment_status, 'confirmed'::public.appointment_status, 'canceled'::public.appointment_status])
);

-- 18. Scope imaging_centers insert policy to caller's admin_id and unverified
DROP POLICY IF EXISTS "Authenticated users can create imaging centers" ON public.imaging_centers;
CREATE POLICY "Authenticated users can create imaging centers"
ON public.imaging_centers
FOR INSERT
TO authenticated
WITH CHECK (
  admin_id = auth.uid()
  AND COALESCE(is_verified, false) = false
);

-- 19. Tighten appointment_sessions RLS & fn_session_to_finance_entry
DROP POLICY IF EXISTS "Doctors can manage their sessions" ON public.appointment_sessions;
CREATE POLICY "Doctors can manage their sessions"
ON public.appointment_sessions
FOR ALL
TO authenticated
USING (
  doctor_id IN (SELECT d.id FROM public.doctors d WHERE d.user_id = auth.uid())
  AND EXISTS (
    SELECT 1 FROM public.appointments a
    WHERE a.id = appointment_sessions.appointment_id
      AND a.doctor_id = appointment_sessions.doctor_id
  )
)
WITH CHECK (
  doctor_id IN (SELECT d.id FROM public.doctors d WHERE d.user_id = auth.uid())
  AND EXISTS (
    SELECT 1 FROM public.appointments a
    WHERE a.id = appointment_sessions.appointment_id
      AND a.doctor_id = appointment_sessions.doctor_id
  )
);

CREATE OR REPLACE FUNCTION public.fn_session_to_finance_entry()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_appt        RECORD;
  v_amount_cts  integer := 0;
  v_practice_cur text := 'USD';
  v_doctor_cur   text := 'USD';
  v_already_paid numeric := 0;
BEGIN
  IF NEW.ended_at IS NULL THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' AND OLD.ended_at IS NOT NULL THEN
    RETURN NEW;
  END IF;
  -- Require a real session duration
  IF NEW.started_at IS NULL OR NEW.ended_at < NEW.started_at THEN
    RETURN NEW;
  END IF;

  SELECT a.id, a.practice_id, a.doctor_id, a.patient_id, a.status,
         COALESCE(p.price, p.default_cost, d.consultation_fee, 0) AS unit_price
  INTO v_appt
  FROM public.appointments a
  LEFT JOIN public.procedures p ON p.id = a.procedure_id
  LEFT JOIN public.doctors d    ON d.id = a.doctor_id
  WHERE a.id = NEW.appointment_id;

  IF NOT FOUND THEN RETURN NEW; END IF;
  -- Only record income when the session matches the appointment's doctor and the appointment is completed
  IF v_appt.doctor_id IS DISTINCT FROM NEW.doctor_id OR v_appt.status <> 'completed'::public.appointment_status THEN
    RETURN NEW;
  END IF;

  SELECT COALESCE(SUM(amount), 0) INTO v_already_paid
  FROM public.payments
  WHERE appointment_id = v_appt.id AND status IN ('completed','paid');

  v_amount_cts := FLOOR(GREATEST(0, COALESCE(v_appt.unit_price, 0) - v_already_paid) * 100)::int;
  IF v_amount_cts <= 0 THEN RETURN NEW; END IF;

  SELECT COALESCE(currency,'USD') INTO v_practice_cur FROM public.practices WHERE id = v_appt.practice_id;
  SELECT COALESCE(currency,'USD') INTO v_doctor_cur   FROM public.doctors   WHERE id = v_appt.doctor_id;

  IF v_appt.practice_id IS NOT NULL THEN
    INSERT INTO public.finance_entries
      (entity_type, entity_id, entry_type, amount_cents, currency, occurred_at, description, reference, source, metadata)
    VALUES
      ('practice', v_appt.practice_id, 'income', v_amount_cts, COALESCE(v_practice_cur,'USD'),
       NEW.ended_at, 'Appointment session', v_appt.id::text, 'appointment_session',
       jsonb_build_object('session_id', NEW.id, 'doctor_id', v_appt.doctor_id, 'patient_id', v_appt.patient_id))
    ON CONFLICT (entity_type, entity_id, reference) WHERE source = 'appointment_session' DO NOTHING;
  END IF;

  IF v_appt.doctor_id IS NOT NULL THEN
    INSERT INTO public.finance_entries
      (entity_type, entity_id, entry_type, amount_cents, currency, occurred_at, description, reference, source, metadata)
    VALUES
      ('doctor', v_appt.doctor_id, 'income', v_amount_cts, COALESCE(v_doctor_cur,'USD'),
       NEW.ended_at, 'Appointment session', v_appt.id::text, 'appointment_session',
       jsonb_build_object('session_id', NEW.id, 'practice_id', v_appt.practice_id, 'patient_id', v_appt.patient_id))
    ON CONFLICT (entity_type, entity_id, reference) WHERE source = 'appointment_session' DO NOTHING;
  END IF;

  RETURN NEW;
END;
$function$;

-- 20. Validate procedure price against catalog in autobill_appointment_procedure
CREATE OR REPLACE FUNCTION public.autobill_appointment_procedure()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_price numeric;
  v_catalog_price numeric;
  v_currency text;
  v_practice uuid;
  v_doctor uuid;
  v_doctor_user uuid;
  v_patient uuid;
  v_desc text;
  v_existing uuid;
BEGIN
  SELECT a.practice_id, a.doctor_id, a.patient_id
    INTO v_practice, v_doctor, v_patient
  FROM public.appointments a WHERE a.id = NEW.appointment_id;

  v_patient := COALESCE(NEW.patient_id, v_patient);
  SELECT d.user_id INTO v_doctor_user FROM public.doctors d WHERE d.id = v_doctor;

  -- Derive authoritative price from procedures catalog when procedure_id is linked
  IF NEW.procedure_id IS NOT NULL THEN
    SELECT COALESCE(p.price, p.default_cost, 0), p.name
      INTO v_catalog_price, v_desc
    FROM public.procedures p
    WHERE p.id = NEW.procedure_id
      AND (p.doctor_id = v_doctor OR (v_practice IS NOT NULL AND p.practice_id = v_practice));

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Procedure does not belong to this doctor or practice' USING ERRCODE = '42501';
    END IF;
    v_price := COALESCE(v_catalog_price, 0);
  ELSE
    v_price := GREATEST(0, COALESCE(NEW.estimated_cost, 0));
  END IF;

  v_currency := lower(COALESCE(NEW.currency, 'usd'));
  v_desc := COALESCE(v_desc, NULLIF(NEW.procedure_notes, ''), 'Procedure');

  SELECT bt.id INTO v_existing
  FROM public.billing_transactions bt
  WHERE (bt.appointment_procedure_id = NEW.id OR bt.metadata->>'source_id' = NEW.id::text)
    AND bt.transaction_type = 'charge'
  LIMIT 1;

  IF COALESCE(v_price, 0) <= 0 THEN
    IF v_existing IS NOT NULL THEN
      DELETE FROM public.billing_transactions WHERE id = v_existing AND status = 'pending';
    END IF;
    RETURN NEW;
  END IF;

  IF v_existing IS NOT NULL THEN
    UPDATE public.billing_transactions
    SET amount = ROUND(v_price)::integer,
        amount_cents = ROUND(v_price * 100)::integer,
        description = v_desc,
        patient_id = v_patient,
        practice_id = COALESCE(practice_id, v_practice),
        currency = v_currency,
        updated_at = now()
    WHERE id = v_existing AND status = 'pending';
    RETURN NEW;
  END IF;

  INSERT INTO public.billing_transactions (
    user_id, practice_id, appointment_id, patient_id,
    amount, amount_cents, currency, transaction_type, status,
    description, appointment_procedure_id, entity_type, entity_id, metadata
  ) VALUES (
    COALESCE(v_patient, v_doctor_user, NEW.prescribed_by),
    v_practice, NEW.appointment_id, v_patient,
    ROUND(v_price)::integer, ROUND(v_price * 100)::integer, v_currency,
    'charge', 'pending', v_desc, NEW.id,
    CASE WHEN v_doctor IS NOT NULL THEN 'doctor' END, v_doctor,
    jsonb_build_object(
      'source', 'appointment_procedure',
      'source_table', 'appointment_procedures',
      'source_id', NEW.id::text,
      'procedure_name', v_desc
    )
  );

  RETURN NEW;
END;
$function$;

-- 21. Replace unbound storage.objects SELECT policy on showcase bucket with super_admin-only SELECT
DROP POLICY IF EXISTS "Showcase files readable when published" ON storage.objects;
DROP POLICY IF EXISTS "Super admins can read showcase files" ON storage.objects;
CREATE POLICY "Super admins can read showcase files"
ON storage.objects
FOR SELECT
TO authenticated
USING (
  bucket_id = 'showcase'
  AND public.has_role(auth.uid(), 'super_admin'::public.app_role)
);