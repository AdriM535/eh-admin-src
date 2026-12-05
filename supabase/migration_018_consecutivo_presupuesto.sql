-- ---------------------------------------------------------------------------
-- Consecutivo automático del número de presupuesto.
--
-- Decisiones confirmadas (05/12/2026, tras inventariar `presupuestos.numero`
-- en producción: 29 de 36 sin número, 6 recientes con el patrón limpio
-- Pre-2026-0250..0255, y un caso suelto PRE-2026-103 que no encaja):
--   - Formato: PRE-{año}-{4 dígitos con ceros a la izquierda}, p.ej. PRE-2026-0256.
--   - Se reinicia cada 1 de enero (PRE-2027 empieza otra vez en 0001).
--   - El contador de 2026 arranca en 256 (siguiente después del 255 real).
--   - Los presupuestos existentes (con número, sin número, o con el formato
--     atípico PRE-2026-103) NO se tocan — el consecutivo solo se asigna a
--     presupuestos nuevos, al guardarlos por primera vez, y solo si no se
--     escribió ya un número a mano.
--
-- presupuesto_consecutivos guarda, por año, el último número ya repartido.
-- siguiente_numero_presupuesto() lo incrementa de forma atómica (el propio
-- UPSERT de Postgres bloquea la fila del año), así que dos guardados
-- simultáneos nunca reciben el mismo número.
-- ---------------------------------------------------------------------------

create table if not exists presupuesto_consecutivos (
  anio integer primary key,
  ultimo integer not null default 0
);

-- Semilla: el último número real visto en producción a 05/12/2026 es 255
-- (PRE-2026-0255) — el próximo automático debe ser 256.
insert into presupuesto_consecutivos (anio, ultimo) values (2026, 255)
on conflict (anio) do nothing;

create or replace function siguiente_numero_presupuesto(p_anio integer)
returns text
language plpgsql
security invoker
as $$
declare
  v_ultimo integer;
begin
  insert into presupuesto_consecutivos (anio, ultimo)
  values (p_anio, 1)
  on conflict (anio) do update set ultimo = presupuesto_consecutivos.ultimo + 1
  returning ultimo into v_ultimo;

  return 'PRE-' || p_anio || '-' || lpad(v_ultimo::text, 4, '0');
end;
$$;

create or replace function asignar_numero_presupuesto()
returns trigger
language plpgsql
security invoker
as $$
begin
  if new.numero is null or trim(new.numero) = '' then
    new.numero := siguiente_numero_presupuesto(extract(year from coalesce(new.fecha, current_date))::integer);
  end if;
  return new;
end;
$$;

drop trigger if exists trg_asignar_numero_presupuesto on presupuestos;
create trigger trg_asignar_numero_presupuesto
before insert on presupuestos
for each row
execute function asignar_numero_presupuesto();

grant execute on function siguiente_numero_presupuesto(integer) to authenticated;

-- Solo admin/directivo tocan presupuestos (igual que la propia tabla
-- presupuestos), así que el contador tiene el mismo nivel de acceso.
alter table presupuesto_consecutivos enable row level security;
drop policy if exists "admin_full_access" on presupuesto_consecutivos;
create policy "admin_full_access" on presupuesto_consecutivos for all to authenticated
  using (is_staff()) with check (is_staff());
