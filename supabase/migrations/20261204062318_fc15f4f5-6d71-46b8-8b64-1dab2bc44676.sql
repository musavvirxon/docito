CREATE OR REPLACE FUNCTION public.guard_doctor_patient_opening_balance()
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

  IF TG_OP = 'INSERT' THEN
    IF NEW.opening_balance_amount IS NOT NULL AND NEW.opening_balance_amount <> 0 THEN
      RAISE EXCEPTION 'Opening balance must be recorded via verified billing charges' USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' AND NEW.opening_balance_amount IS DISTINCT FROM OLD.opening_balance_amount THEN
    RAISE EXCEPTION 'Opening balance cannot be directly modified' USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.guard_doctor_patient_opening_balance() FROM public, anon, authenticated;

DROP TRIGGER IF EXISTS trg_guard_doctor_patient_opening_balance ON public.doctor_patients;
CREATE TRIGGER trg_guard_doctor_patient_opening_balance
  BEFORE INSERT OR UPDATE ON public.doctor_patients
  FOR EACH ROW EXECUTE FUNCTION public.guard_doctor_patient_opening_balance();