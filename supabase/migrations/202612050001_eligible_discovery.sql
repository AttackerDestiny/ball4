-- Refill a room's usable pool even when the shared cache contains busy servers.
begin;
do $patch$
declare
  body text;
  old_count text := 'if (select count(*) from vichop.candidates)<35 then';
begin
  body := pg_get_functiondef('public.vichop_rpc(text,text,jsonb)'::regprocedure);
  if position('-- Refill from destinations this device can actually use.' in body)>0 then return; end if;
  if position(old_count in body)=0 then raise exception 'Unrecognized allocation refill implementation'; end if;
  body := replace(body, old_count, $replacement$
    -- Refill from destinations this device can actually use.
    if (select count(*) from vichop.candidates c
      where c.discovered_at>t-interval '180 seconds'
        and c.playing<least(c.max_players,least(6,greatest(1,coalesce((p_args->>'maxInServer')::integer,6))))
        and c.job_id<>current_job and (previous_job is null or c.job_id<>previous_job)
        and not exists(select 1 from vichop.reservations s where s.job_id=c.job_id and s.expires_at>t)
        and not exists(select 1 from vichop.jobs q where q.job_id=c.job_id and q.status in ('queued','claimed'))
        and not exists(select 1 from vichop.visits v where v.device_id=d.id and v.job_id=c.job_id and v.visited_at>t-interval '10 minutes')
        and not exists(select 1 from vichop.fleet_visits f where f.job_id=c.job_id and f.visited_at>t-interval '45 seconds'))<35 then
  $replacement$);
  body := replace(body, 'discovery_expires_at=t+interval ''45 seconds''', $replacement$
    discovery_expires_at=t+interval '45 seconds',
    -- Ascending pages beyond this population cap cannot supply a destination.
    -- Rewind only for population exhaustion, preserving pagination for visits.
    cursor=case when (select min(c.playing) from vichop.candidates c
      where c.discovered_at>t-interval '180 seconds')>=least(6,greatest(1,coalesce((p_args->>'maxInServer')::integer,6)))
      then '' else cursor end
  $replacement$);
  -- A cache full of unsuitable entries must also have room for the new page.
  body := replace(body, 'insert into vichop.candidates(job_id,playing,max_players,discovered_at)', $replacement$
    delete from vichop.candidates where job_id in (
      select job_id from vichop.candidates order by playing desc,discovered_at
      limit greatest(0,(select count(*)::integer from vichop.candidates)+jsonb_array_length(payload)-500)
    );
    limit_count := greatest(0,500-(select count(*)::integer from vichop.candidates));
    insert into vichop.candidates(job_id,playing,max_players,discovered_at)
  $replacement$);
  execute body;
end;
$patch$;
commit;
