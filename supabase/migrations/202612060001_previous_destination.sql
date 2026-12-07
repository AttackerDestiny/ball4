-- Reusing a prepared lease must honor the same previous-server exclusion as
-- selecting a fresh candidate. Otherwise clients reject it on every retry.
begin;
do $patch$
declare
  body text;
  old_lookup text := 'where device_id=d.id and not is_current and not departing and expires_at>t and job_id<>current_job';
begin
  body := pg_get_functiondef('public.vichop_rpc(text,text,jsonb)'::regprocedure);
  if position('-- Discard a prepared lease for the previous server.' in body)>0 then return; end if;
  if position(old_lookup in body)=0 then raise exception 'Unrecognized prepared reservation lookup'; end if;
  body := replace(body, 'select * into prepared from vichop.reservations', $replacement$
    -- Discard a prepared lease for the previous server.
    delete from vichop.reservations
      where device_id=d.id and not is_current and not departing and job_id=previous_job;
    select * into prepared from vichop.reservations
  $replacement$);
  body := replace(body, old_lookup, old_lookup || ' and (previous_job is null or job_id<>previous_job)');
  execute body;
end;
$patch$;
commit;
