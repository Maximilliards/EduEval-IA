begin;

grant update (unit_type, name, code)
  on public.academic_units to authenticated;

grant update (name, code)
  on public.programs to authenticated;

grant update (code, title, description)
  on public.courses to authenticated;

grant update (label, starts_on, ends_on)
  on public.academic_years to authenticated;

grant update (code, label, position, starts_on, ends_on)
  on public.academic_periods to authenticated;

commit;