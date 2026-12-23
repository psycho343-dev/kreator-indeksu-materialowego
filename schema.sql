-- Run once in a new Supabase project. No service key in browser.
begin;
create table public.members(uid uuid primary key references auth.users(id), role text not null check(role in ('operator','reviewer','approver','admin')));
create table public.requests(id uuid primary key default gen_random_uuid(), owner uuid not null default auth.uid() references auth.users(id), payload jsonb not null, status text not null default 'draft', reviewer uuid, decision text, created_at timestamptz default now());
create sequence public.material_seq start 101;
create table public.materials(code text primary key, request_id uuid unique references public.requests(id), payload jsonb not null, identity_key text unique not null, created_at timestamptz default now());
create table public.events(id bigint generated always as identity primary key, request_id uuid references public.requests(id), actor uuid, action text, reason text, created_at timestamptz default now());
create table public.guides(class_key text, version integer, definition jsonb not null, primary key(class_key,version));
create function public.my_role() returns text language sql stable security definer set search_path='' as $$select role from public.members where uid=auth.uid()$$;
alter table public.members enable row level security; alter table public.requests enable row level security; alter table public.materials enable row level security; alter table public.events enable row level security; alter table public.guides enable row level security;
create policy member_self on public.members for select to authenticated using(uid=auth.uid());
create policy request_read on public.requests for select to authenticated using(owner=auth.uid() or public.my_role() in ('reviewer','approver','admin'));
create policy material_read on public.materials for select to authenticated using(public.my_role() is not null);
create policy events_read on public.events for select to authenticated using(exists(select 1 from public.requests r where r.id=request_id));
create policy guides_read on public.guides for select to authenticated using(public.my_role() is not null);
create function public.submit_material(p jsonb) returns uuid language plpgsql security definer set search_path='' as $$declare i uuid; begin if public.my_role() is null then raise exception 'No role'; end if; if not exists(select 1 from public.guides where class_key=p->>'classKey') or coalesce(trim(p#>>'{values,manufacturer}'),'')='' or coalesce(trim(p#>>'{values,mpn}'),'')='' or coalesce(trim(p#>>'{values,source}'),'')='' then raise exception 'Missing identity'; end if; insert into public.requests(owner,payload,status) values(auth.uid(),p,'submitted') returning id into i; insert into public.events(request_id,actor,action) values(i,auth.uid(),'submitted'); return i; end$$;
create function public.transition_material(i uuid, target text, reason text) returns text language plpgsql security definer set search_path='' as $$declare r public.requests; role_name text:=public.my_role(); code_new text; identity_new text; begin select * into r from public.requests where id=i for update; if not found or role_name is null or coalesce(trim(reason),'')='' then raise exception 'Invalid request'; end if; if r.status='submitted' and target in ('reviewed','correction','rejected') and role_name in ('reviewer','admin') and r.owner<>auth.uid() then update public.requests set reviewer=auth.uid() where id=i; elsif r.status='reviewed' and target in ('approved','correction','rejected') and role_name in ('approver','admin') and r.owner<>auth.uid() and r.reviewer<>auth.uid() then if target='approved' then identity_new:=lower(trim(r.payload#>>'{values,manufacturer}'))||':'||lower(trim(r.payload#>>'{values,mpn}')); code_new:=(select definition->>'prefix' from public.guides where class_key=r.payload->>'classKey' order by version desc limit 1)||'-'||lpad(nextval('public.material_seq')::text,6,'0'); insert into public.materials(code,request_id,payload,identity_key) values(code_new,i,r.payload,identity_new); end if; else raise exception 'Forbidden transition'; end if; update public.requests set status=target,decision=reason where id=i; insert into public.events(request_id,actor,action,reason) values(i,auth.uid(),target,reason); return code_new; end$$;
revoke all on function public.submit_material(jsonb),public.transition_material(uuid,text,text),public.my_role() from public,anon;
grant execute on function public.submit_material(jsonb),public.transition_material(uuid,text,text),public.my_role() to authenticated;
commit;
create function public.publish_guide(k text,d jsonb) returns void language plpgsql security definer set search_path='' as $$begin if public.my_role() is distinct from 'admin' then raise exception 'Forbidden'; end if; if jsonb_typeof(d->'fields') is distinct from 'array' then raise exception 'Invalid guide'; end if; insert into public.guides values(k,(d->>'version')::int,d); end$$;
revoke all on function public.publish_guide(text,jsonb) from public,anon;
grant execute on function public.publish_guide(text,jsonb) to authenticated;
-- Extended validation and resubmission. Execute in a clean test project.
create table public.otd_versions(version integer primary key, concepts jsonb not null);
alter table public.otd_versions enable row level security;
create policy otd_read on public.otd_versions for select to authenticated using(public.my_role() is not null);
create function public.validate_payload(p jsonb) returns void language plpgsql security definer set search_path='' as $$
declare g jsonb; f jsonb; v jsonb:=p->'values'; x jsonb; k text; w jsonb; n numeric; t text; total integer:=0; i integer;
begin
 select definition into g from public.guides where class_key=p->>'classKey' order by version desc limit 1;
 if g is null or (p->>'ig')::int is distinct from (g->>'version')::int or jsonb_typeof(v) is distinct from 'object' then raise exception 'Invalid IG'; end if;
 if coalesce(trim(p->>'rawName'),'')='' then raise exception 'Missing name'; end if;
 for f in select value from jsonb_array_elements(g->'fields') loop
 k:=f->>'key'; x:=v->k; w:=f->'when';
 if w is not null and w<>'null'::jsonb then
 if w ? 'present' and coalesce(v->>(w->>'key'),'')='' or w ? 'in' and not coalesce((w->'in') ? (v->>(w->>'key')),false) or w ? 'contains' and not coalesce((v->(w->>'key')) ? (w->>'contains'),false) then
 if x is not null then raise exception 'Inactive field %',k; end if; continue; end if; end if;
 if x is null or x='null'::jsonb or x='""'::jsonb or x='[]'::jsonb then if coalesce((f->>'required')::boolean,false) then raise exception 'Missing %',k; end if; continue; end if;
 t:=v->>k;
 case f->>'type'
 when 'number' then if t='nie dotyczy' and coalesce((f->>'na')::boolean,false) then continue; end if; if t !~ '^[0-9]+(\.[0-9]+)?$' then raise exception 'Invalid number %',k; end if; n:=t::numeric; if n<(f->>'min')::numeric or n>(f->>'max')::numeric then raise exception 'Range %',k; end if;
 when 'enum' then if not coalesce((f->'options') ? t,false) then raise exception 'Invalid enum %',k; end if;
 when 'multi' then if jsonb_typeof(x)<>'array' or not (f->'options') @> x then raise exception 'Invalid list %',k; end if;
 when 'gtin' then if t !~ '^([0-9]{8}|[0-9]{12,14})$' then raise exception 'Invalid GTIN'; end if; total:=0; for i in 1..length(t) loop total:=total+substring(t,length(t)-i+1,1)::int * case when i%2=0 then 3 else 1 end; end loop; if total%10<>0 then raise exception 'Invalid GTIN checksum'; end if;
 when 'text' then if jsonb_typeof(x)<>'string' or length(trim(t))=0 or length(t)>600 then raise exception 'Invalid text %',k; end if;
 else raise exception 'Unknown type'; end case;
 end loop;
 if coalesce(trim(v->>'manufacturer'),'')='' or coalesce(trim(v->>'mpn'),'')='' or coalesce(trim(v->>'source'),'')='' then raise exception 'Missing identity'; end if;
end$$;
revoke all on function public.validate_payload(jsonb) from public,anon,authenticated;
create function public.request_guard() returns trigger language plpgsql security definer set search_path='' as $$begin if new.status in ('submitted','reviewed','approved') then perform public.validate_payload(new.payload); end if; return new; end$$;
create trigger request_validate before insert or update on public.requests for each row execute function public.request_guard();
create function public.resubmit_material(i uuid,p jsonb) returns void language plpgsql security definer set search_path='' as $$begin update public.requests set payload=p,status='submitted',reviewer=null,decision=null where id=i and owner=auth.uid() and status='correction'; if not found then raise exception 'Forbidden'; end if; insert into public.events(request_id,actor,action) values(i,auth.uid(),'resubmitted'); end$$;
revoke all on function public.resubmit_material(uuid,jsonb) from public,anon; grant execute on function public.resubmit_material(uuid,jsonb) to authenticated;
create function public.material_guard() returns trigger language plpgsql security definer set search_path='' as $$begin if new.request_id is not null then perform public.validate_payload(new.payload); if coalesce(new.payload#>>'{values,gtin}','')<>'' then perform pg_advisory_xact_lock(hashtext(lpad(new.payload#>>'{values,gtin}',14,'0'))); if exists(select 1 from public.materials where lpad(payload#>>'{values,gtin}',14,'0')=lpad(new.payload#>>'{values,gtin}',14,'0')) then raise exception 'GTIN conflict'; end if; end if; end if; return new; end$$;
create trigger material_validate before insert on public.materials for each row execute function public.material_guard();
create table public.quality_history(id bigint generated always as identity primary key, recorded_at timestamptz default now(), count_materials bigint, missing_source bigint);
alter table public.quality_history enable row level security;
create policy quality_read on public.quality_history for select to authenticated using(public.my_role() is not null);
create function public.capture_quality() returns trigger language plpgsql security definer set search_path='' as $$begin insert into public.quality_history(count_materials,missing_source) select count(*),count(*) filter(where coalesce(payload#>>'{values,source}','')='') from public.materials; return null; end$$;
create trigger quality_capture after insert on public.materials for each statement execute function public.capture_quality();
create unique index materials_gtin_unique on public.materials ((lpad(payload#>>'{values,gtin}',14,'0'))) where coalesce(payload#>>'{values,gtin}','')<>'';
create function public.publish_otd(k text,n text,d text) returns void language plpgsql security definer set search_path='' as $$declare o public.otd_versions; begin if public.my_role() is distinct from 'admin' or k !~ '^[a-z][a-z0-9-]*$' or coalesce(trim(n),'')='' or coalesce(trim(d),'')='' then raise exception 'Invalid or forbidden'; end if; lock table public.otd_versions in exclusive mode; select * into o from public.otd_versions order by version desc limit 1; if o.concepts ? k then raise exception 'Existing concept'; end if; insert into public.otd_versions values(o.version+1,o.concepts||jsonb_build_object(k,jsonb_build_object('id','urn:poc:otd:'||k,'name',n,'definition',d,'syn','[]'::jsonb,'amb','[]'::jsonb,'lang','pl'))); end$$;
revoke all on function public.publish_otd(text,text,text) from public,anon;grant execute on function public.publish_otd(text,text,text) to authenticated;
