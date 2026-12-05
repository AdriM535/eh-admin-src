-- Gestión de Obras — Estructuras Humanizadoras
-- Esquema Supabase: operación COMPARTIDA por todo el equipo (Sindy + quien
-- ella invite). Cualquier usuario autenticado (auth.role() = 'authenticated')
-- puede leer y escribir todas las filas de todas las tablas. El control de
-- acceso real se hace decidiendo QUIÉN puede tener una cuenta (ver README:
-- desactivar el alta pública e invitar manualmente a cada persona del equipo
-- desde el panel de Supabase).

create extension if not exists "pgcrypto";

-- ---------------------------------------------------------------------------
-- CLIENTES
-- ---------------------------------------------------------------------------
create table if not exists clientes (
  id uuid primary key default gen_random_uuid(),
  nombre text not null,
  nif text,
  telefono text,
  email text,
  direccion text,                                  -- histórico, en desuso a favor de los campos de abajo
  calle text,
  numero text,
  interior text,
  municipio text,
  provincia text,
  cp text,
  notas text,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- OBRAS / PROYECTOS
-- ---------------------------------------------------------------------------
create table if not exists obras (
  id uuid primary key default gen_random_uuid(),
  nombre text not null,
  codigo text unique,    -- código consecutivo AAAA-NNN, se reinicia cada año, asignado al crear la obra
  cliente_id uuid references clientes(id) on delete set null,
  direccion text,
  ciudad text,
  estado text not null default 'presupuesto',    -- presupuesto | activa | finalizada | cancelada
  fecha_inicio date,
  fecha_fin date,
  notas text,
  facturada boolean not null default false,      -- para obras sin factura de venta formal (trabajos pequeños cobrados directamente)
  cobrada boolean not null default false,
  metodo_cobro text,                             -- cuenta | efectivo
  importe_directo numeric,                       -- importe cobrado directamente, sin factura de venta
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);
create index if not exists obras_cliente_id_idx on obras(cliente_id);

-- ---------------------------------------------------------------------------
-- PERSONAL (empleados directos y autónomos/especialistas externos)
-- ---------------------------------------------------------------------------
create table if not exists personal (
  id uuid primary key default gen_random_uuid(),
  nombre text not null,
  tipo text not null default 'empleado',          -- empleado | autonomo
  especialidad text,                              -- solo si tipo = autonomo: albañilería, electricidad…
  nif text,
  telefono text,
  email text,
  activo boolean not null default true,
  notas text,
  numero_afiliacion_ss text,
  categoria text,                                 -- categoría profesional (ej. Técnico de mantenimiento)
  grupo_cotizacion text,                          -- grupo de cotización a la Seguridad Social (1-11)
  fecha_ingreso date,                             -- fecha de antigüedad
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

-- La obra puede tener una persona (empleado o autónomo) como responsable.
alter table obras add column if not exists responsable_id uuid references personal(id) on delete set null;
create index if not exists obras_responsable_id_idx on obras(responsable_id);

-- ---------------------------------------------------------------------------
-- FACTURAS DE VENTA (ingresos a clientes)
-- ---------------------------------------------------------------------------
create table if not exists facturas_venta (
  id uuid primary key default gen_random_uuid(),
  obra_id uuid references obras(id) on delete set null,
  cliente_id uuid references clientes(id) on delete set null,
  serie text,
  numero text,
  fecha_expedicion date,
  fecha_cobro date,
  base_imponible numeric,
  tipo_iva numeric default 21,
  total_iva numeric,
  total numeric not null default 0,
  cobrado boolean not null default false,
  metodo_cobro text,                              -- cuenta | efectivo
  en_b boolean not null default false,             -- cobro no declarado, control interno
  notas text,
  adjunto_path text,
  adjunto_nombre text,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);
create index if not exists facturas_venta_obra_id_idx on facturas_venta(obra_id);
create index if not exists facturas_venta_cliente_id_idx on facturas_venta(cliente_id);

-- La factura de venta que se crea automáticamente al marcar una obra como
-- "facturada" (facturación directa, sin factura formal previa) — permite
-- actualizar esa misma factura en vez de crear una nueva en cada guardado.
alter table obras add column if not exists factura_directa_id uuid references facturas_venta(id) on delete set null;

-- ---------------------------------------------------------------------------
-- FACTURAS DE COMPRA (gastos): cabecera de la factura. Se asigna a UNA obra,
-- o si no es de una obra concreta, se clasifica como insumo general
-- (gasolina, mantenimiento, material general, autónomo, otro). Los productos
-- de la factura van en factura_compra_lineas.
-- ---------------------------------------------------------------------------
create table if not exists facturas_compra (
  id uuid primary key default gen_random_uuid(),
  obra_id uuid references obras(id) on delete set null,
  categoria_general text,                         -- gasolina | mantenimiento | material_general | autonomo | otro (solo si no hay obra_id)
  personal_id uuid references personal(id) on delete set null,
  entrega_efectivo_id uuid,                       -- si el pago sale de una entrega de caja (ver entregas_efectivo), referencia añadida más abajo
  fecha date,
  proveedor text,                                 -- comercio
  numero_factura text,
  total numeric not null default 0,               -- suma de factura_compra_lineas.importe
  metodo_pago text,                               -- efectivo | tarjeta | transferencia
  pagado_por text,
  pagado boolean not null default true,
  notas text,
  adjunto_path text,
  adjunto_nombre text,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);
create index if not exists facturas_compra_obra_id_idx on facturas_compra(obra_id);
create index if not exists facturas_compra_personal_id_idx on facturas_compra(personal_id);
create index if not exists facturas_compra_entrega_efectivo_id_idx on facturas_compra(entrega_efectivo_id);

-- ---------------------------------------------------------------------------
-- ENTREGAS DE EFECTIVO (caja): dinero que Sindy entrega a un empleado para
-- que compre algo. Se descuenta de caja en el momento de la entrega. Las
-- facturas de compra pagadas con ese dinero se vinculan aquí (campo
-- entrega_efectivo_id en facturas_compra) para saber qué falta justificar.
-- ---------------------------------------------------------------------------
create table if not exists entregas_efectivo (
  id uuid primary key default gen_random_uuid(),
  personal_id uuid references personal(id) on delete set null,
  fecha date not null default current_date,
  importe numeric not null default 0,
  concepto text,
  notas text,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);
create index if not exists entregas_efectivo_personal_id_idx on entregas_efectivo(personal_id);

do $$
begin
  alter table facturas_compra add constraint facturas_compra_entrega_efectivo_id_fkey
    foreign key (entrega_efectivo_id) references entregas_efectivo(id) on delete set null;
exception when duplicate_object then
  null;
end $$;

create table if not exists factura_compra_lineas (
  id uuid primary key default gen_random_uuid(),
  factura_compra_id uuid not null references facturas_compra(id) on delete cascade,
  producto text not null,
  cantidad numeric not null default 1,
  precio_unitario numeric not null default 0,
  tasa_iva numeric not null default 21,
  precio_unitario_con_iva numeric not null default 0,
  importe numeric not null default 0,
  orden integer not null default 0,
  created_at timestamptz not null default now()
);
create index if not exists factura_compra_lineas_factura_compra_id_idx on factura_compra_lineas(factura_compra_id);

-- ---------------------------------------------------------------------------
-- Guardado atómico de facturas de compra (cabecera + líneas de producto) en
-- una sola transacción — ver migration_013_atomic_factura_compra.sql para el
-- razonamiento completo.
-- ---------------------------------------------------------------------------
create or replace function guardar_factura_compra(
  p_id uuid,
  p_header jsonb,
  p_lineas jsonb
) returns facturas_compra
language plpgsql
security invoker
as $$
declare
  v_row facturas_compra;
begin
  if p_id is null then
    insert into facturas_compra (
      obra_id, categoria_general, personal_id, entrega_efectivo_id, fecha,
      proveedor, numero_factura, total, metodo_pago, pagado_por, pagado,
      notas, adjunto_path, adjunto_nombre, created_by
    ) values (
      nullif(p_header->>'obra_id', '')::uuid,
      p_header->>'categoria_general',
      nullif(p_header->>'personal_id', '')::uuid,
      nullif(p_header->>'entrega_efectivo_id', '')::uuid,
      nullif(p_header->>'fecha', '')::date,
      p_header->>'proveedor',
      p_header->>'numero_factura',
      coalesce((p_header->>'total')::numeric, 0),
      p_header->>'metodo_pago',
      p_header->>'pagado_por',
      coalesce((p_header->>'pagado')::boolean, true),
      p_header->>'notas',
      p_header->>'adjunto_path',
      p_header->>'adjunto_nombre',
      auth.uid()
    ) returning * into v_row;
  else
    update facturas_compra set
      obra_id = nullif(p_header->>'obra_id', '')::uuid,
      categoria_general = p_header->>'categoria_general',
      personal_id = nullif(p_header->>'personal_id', '')::uuid,
      entrega_efectivo_id = nullif(p_header->>'entrega_efectivo_id', '')::uuid,
      fecha = nullif(p_header->>'fecha', '')::date,
      proveedor = p_header->>'proveedor',
      numero_factura = p_header->>'numero_factura',
      total = coalesce((p_header->>'total')::numeric, 0),
      metodo_pago = p_header->>'metodo_pago',
      pagado_por = p_header->>'pagado_por',
      pagado = coalesce((p_header->>'pagado')::boolean, true),
      notas = p_header->>'notas',
      adjunto_path = p_header->>'adjunto_path',
      adjunto_nombre = p_header->>'adjunto_nombre'
    where id = p_id
    returning * into v_row;

    if not found then
      raise exception 'Factura de compra % no encontrada o sin permiso para editarla', p_id;
    end if;

    delete from factura_compra_lineas where factura_compra_id = v_row.id;
  end if;

  insert into factura_compra_lineas (
    factura_compra_id, producto, cantidad, precio_unitario, tasa_iva,
    precio_unitario_con_iva, importe, orden
  )
  select
    v_row.id,
    l->>'producto',
    coalesce((l->>'cantidad')::numeric, 1),
    coalesce((l->>'precio_unitario')::numeric, 0),
    coalesce((l->>'tasa_iva')::numeric, 21),
    coalesce((l->>'precio_unitario_con_iva')::numeric, 0),
    coalesce((l->>'importe')::numeric, 0),
    (ord - 1)::int
  from jsonb_array_elements(coalesce(p_lineas, '[]'::jsonb)) with ordinality as t(l, ord)
  where nullif(trim(l->>'producto'), '') is not null;

  return v_row;
end;
$$;

grant execute on function guardar_factura_compra(uuid, jsonb, jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- ABONOS Y ANTICIPOS DE CLIENTES
-- ---------------------------------------------------------------------------
create table if not exists abonos (
  id uuid primary key default gen_random_uuid(),
  obra_id uuid references obras(id) on delete set null,
  cliente_id uuid references clientes(id) on delete set null,
  fecha date not null default current_date,
  importe numeric not null default 0,
  concepto text,
  es_anticipo boolean not null default false,
  metodo_cobro text,                              -- cuenta | efectivo
  en_b boolean not null default false,
  notas text,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);
create index if not exists abonos_obra_id_idx on abonos(obra_id);
create index if not exists abonos_cliente_id_idx on abonos(cliente_id);

-- ---------------------------------------------------------------------------
-- NÓMINAS (personal tipo "empleado")
-- ---------------------------------------------------------------------------
create table if not exists nominas (
  id uuid primary key default gen_random_uuid(),
  personal_id uuid not null references personal(id) on delete cascade,
  tipo text not null default 'periodica',        -- periodica | bono_extra (pago fuera de nómina normal)
  periodo_inicio date,
  periodo_fin date,
  liquidado numeric not null default 0,           -- histórico: líquido introducido a mano antes del desglose en bruto
  cotizacion_ss numeric not null default 0,       -- histórico
  adicionales numeric not null default 0,
  deducciones numeric not null default 0,
  horas_extra numeric not null default 0,
  total numeric not null default 0,               -- coste empresa (bruto + SS empresa) en nóminas nuevas
  pagado boolean not null default false,
  fecha_pago date,
  notas text,
  salario_bruto numeric,
  irpf_porcentaje numeric,
  irpf_importe numeric,
  ss_empleado numeric,
  ss_empresa numeric,
  liquido numeric,                                -- líquido a percibir, calculado: bruto - irpf - ss_empleado (+ ajustes)
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);
create index if not exists nominas_personal_id_idx on nominas(personal_id);

-- ---------------------------------------------------------------------------
-- PRESUPUESTOS
-- ---------------------------------------------------------------------------
create table if not exists presupuestos (
  id uuid primary key default gen_random_uuid(),
  cliente_id uuid references clientes(id) on delete set null,
  obra_id uuid references obras(id) on delete set null,
  numero text,
  fecha date not null default current_date,
  validez_dias integer default 30,
  estado text not null default 'borrador',        -- borrador | enviado | aceptado | rechazado
  fecha_aceptacion date,                          -- se rellena sola al marcarlo como "Aceptado"
  direccion_obra text,                            -- si es distinta de la del cliente; vacío = misma que el cliente
  notas text,
  iva numeric not null default 21,                -- % de IVA aplicado sobre la base de las líneas
  total numeric not null default 0,               -- base + IVA
  enviado_a text,                                 -- email al que se envió por última vez
  fecha_envio timestamptz,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);
create index if not exists presupuestos_cliente_id_idx on presupuestos(cliente_id);

create table if not exists presupuesto_lineas (
  id uuid primary key default gen_random_uuid(),
  presupuesto_id uuid not null references presupuestos(id) on delete cascade,
  concepto text not null,
  cantidad numeric not null default 1,
  precio_unitario numeric not null default 0,
  importe numeric not null default 0,
  orden integer not null default 0,
  created_at timestamptz not null default now()
);
create index if not exists presupuesto_lineas_presupuesto_id_idx on presupuesto_lineas(presupuesto_id);

-- Guardado atómico de presupuestos (cabecera + líneas) — ver migration_017.
create or replace function guardar_presupuesto(
  p_id uuid,
  p_header jsonb,
  p_lineas jsonb
) returns presupuestos
language plpgsql
security invoker
as $$
declare
  v_row presupuestos;
begin
  if p_id is null then
    insert into presupuestos (
      cliente_id, obra_id, numero, fecha, validez_dias, estado,
      fecha_aceptacion, direccion_obra, notas, iva, total,
      enviado_a, fecha_envio, created_by
    ) values (
      nullif(p_header->>'cliente_id', '')::uuid,
      nullif(p_header->>'obra_id', '')::uuid,
      p_header->>'numero',
      coalesce(nullif(p_header->>'fecha', '')::date, current_date),
      coalesce((p_header->>'validez_dias')::integer, 30),
      coalesce(p_header->>'estado', 'borrador'),
      nullif(p_header->>'fecha_aceptacion', '')::date,
      p_header->>'direccion_obra',
      p_header->>'notas',
      coalesce((p_header->>'iva')::numeric, 21),
      coalesce((p_header->>'total')::numeric, 0),
      p_header->>'enviado_a',
      nullif(p_header->>'fecha_envio', '')::timestamptz,
      auth.uid()
    ) returning * into v_row;
  else
    update presupuestos set
      cliente_id = nullif(p_header->>'cliente_id', '')::uuid,
      obra_id = nullif(p_header->>'obra_id', '')::uuid,
      numero = p_header->>'numero',
      fecha = coalesce(nullif(p_header->>'fecha', '')::date, current_date),
      validez_dias = coalesce((p_header->>'validez_dias')::integer, 30),
      estado = coalesce(p_header->>'estado', 'borrador'),
      fecha_aceptacion = nullif(p_header->>'fecha_aceptacion', '')::date,
      direccion_obra = p_header->>'direccion_obra',
      notas = p_header->>'notas',
      iva = coalesce((p_header->>'iva')::numeric, 21),
      total = coalesce((p_header->>'total')::numeric, 0),
      enviado_a = p_header->>'enviado_a',
      fecha_envio = nullif(p_header->>'fecha_envio', '')::timestamptz
    where id = p_id
    returning * into v_row;

    if not found then
      raise exception 'Presupuesto % no encontrado o sin permiso para editarlo', p_id;
    end if;

    delete from presupuesto_lineas where presupuesto_id = v_row.id;
  end if;

  insert into presupuesto_lineas (
    presupuesto_id, concepto, cantidad, precio_unitario, importe, orden
  )
  select
    v_row.id,
    l->>'concepto',
    coalesce((l->>'cantidad')::numeric, 1),
    coalesce((l->>'precio_unitario')::numeric, 0),
    coalesce((l->>'importe')::numeric, 0),
    (ord - 1)::int
  from jsonb_array_elements(coalesce(p_lineas, '[]'::jsonb)) with ordinality as t(l, ord)
  where nullif(trim(l->>'concepto'), '') is not null;

  return v_row;
end;
$$;

grant execute on function guardar_presupuesto(uuid, jsonb, jsonb) to authenticated;

-- Consecutivo automático de presupuestos (PRE-{año}-{4 dígitos}, se reinicia
-- cada año) — ver migration_018. RLS de presupuesto_consecutivos se habilita
-- más abajo, junto con la de presupuestos, porque depende de is_staff().
create table if not exists presupuesto_consecutivos (
  anio integer primary key,
  ultimo integer not null default 0
);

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

-- ---------------------------------------------------------------------------
-- CATÁLOGO DE SERVICIOS (para elegir al crear un presupuesto)
-- ---------------------------------------------------------------------------
create table if not exists servicios (
  id uuid primary key default gen_random_uuid(),
  nombre text not null,
  descripcion text,
  unidad text,                                    -- ej. m2, hora, ud
  precio_unitario numeric not null default 0,
  categoria text,
  activo boolean not null default true,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- INCIDENCIAS (daños por no seguir protocolo: fotos, medidas, tiempos...)
-- ---------------------------------------------------------------------------
create table if not exists incidencias (
  id uuid primary key default gen_random_uuid(),
  obra_id uuid references obras(id) on delete set null,
  personal_id uuid references personal(id) on delete set null,
  fecha date not null default current_date,
  descripcion text not null,
  coste numeric default 0,
  asumido_empleado boolean not null default false,
  estado text not null default 'pendiente',       -- pendiente | resuelto
  notas text,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);
create index if not exists incidencias_obra_id_idx on incidencias(obra_id);
create index if not exists incidencias_personal_id_idx on incidencias(personal_id);

-- ---------------------------------------------------------------------------
-- PERFILES: rol de cada cuenta.
--   admin      — Administradora/desarrolladora: ve/edita todo, gestiona
--                usuarios/roles, respaldos e importación.
--   directivo  — ve y opera todo el negocio, sin gestionar usuarios ni
--                entrar a Respaldos/Importar.
--   operativo  — obras (cambia a "finalizada" solo con ≥3 fotos de
--                evidencia), incidencias propias, caja en solo lectura y
--                captura de facturas de compra propias.
-- ---------------------------------------------------------------------------
create table if not exists perfiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text,
  nombre text,
  role text not null default 'operativo',           -- admin | directivo | operativo
  personal_id uuid references personal(id) on delete set null,
  created_at timestamptz not null default now()
);

-- Alta automática de perfil (como operativo) cada vez que se registra una
-- cuenta nueva; se asciende manualmente desde la pestaña Usuarios si hace falta.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.perfiles (id, email, role) values (new.id, new.email, 'operativo')
  on conflict (id) do nothing;
  return new;
end;
$$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

create or replace function public.is_admin()
returns boolean language sql security definer set search_path = public stable as $$
  select exists (select 1 from public.perfiles where id = auth.uid() and role = 'admin');
$$;

create or replace function public.my_role()
returns text language sql security definer set search_path = public stable as $$
  select role from public.perfiles where id = auth.uid();
$$;

-- admin o directivo: acceso completo a la operación del negocio.
create or replace function public.is_staff()
returns boolean language sql security definer set search_path = public stable as $$
  select public.my_role() in ('admin', 'directivo');
$$;

-- ---------------------------------------------------------------------------
-- RESPALDO SEMANAL (lo genera la Edge Function weekly-backup)
-- ---------------------------------------------------------------------------
create table if not exists respaldos_semanales (
  id uuid primary key default gen_random_uuid(),
  fecha date not null default current_date,
  storage_path text not null,
  nombre_archivo text not null,
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- OBRA_EVIDENCIAS: fotos adjuntas al marcar una obra como "finalizada".
-- ---------------------------------------------------------------------------
create table if not exists obra_evidencias (
  id uuid primary key default gen_random_uuid(),
  obra_id uuid not null references obras(id) on delete cascade,
  storage_path text not null,
  nombre_archivo text,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);
create index if not exists obra_evidencias_obra_id_idx on obra_evidencias(obra_id);

-- ---------------------------------------------------------------------------
-- ROW LEVEL SECURITY
-- admin/directivo (is_staff): acceso completo a la operación del negocio.
-- Respaldos e Importar (implícito, sin tabla propia) siguen exclusivos de
-- admin. El operativo solo lee obras/personal/entregas de caja, gestiona
-- sus propias facturas de compra e incidencias, y solo puede cerrar una
-- obra ("finalizada") si adjuntó ≥3 fotos de evidencia.
-- ---------------------------------------------------------------------------
alter table perfiles enable row level security;
drop policy if exists "perfiles_select" on perfiles;
create policy "perfiles_select" on perfiles for select to authenticated
  using (id = auth.uid() or is_admin());
drop policy if exists "perfiles_update_admin" on perfiles;
create policy "perfiles_update_admin" on perfiles for update to authenticated
  using (is_admin()) with check (is_admin());

do $$
declare
  t text;
begin
  for t in select unnest(array[
    'clientes','facturas_venta','abonos','nominas','presupuestos','presupuesto_lineas',
    'presupuesto_consecutivos','respaldos_semanales','servicios'
  ])
  loop
    execute format('alter table %I enable row level security;', t);
    execute format('drop policy if exists "team_full_access" on %I;', t);
    execute format('drop policy if exists "admin_full_access" on %I;', t);
    execute format(
      'create policy "admin_full_access" on %I for all to authenticated using (is_staff()) with check (is_staff());',
      t
    );
  end loop;
end $$;
-- respaldos_semanales debe quedar exclusivo de admin (Directivo no entra a Respaldos).
drop policy if exists "admin_full_access" on respaldos_semanales;
create policy "admin_full_access" on respaldos_semanales for all to authenticated using (is_admin()) with check (is_admin());

do $$
declare
  t text;
begin
  for t in select unnest(array['obras','personal','entregas_efectivo'])
  loop
    execute format('alter table %I enable row level security;', t);
    execute format('drop policy if exists "team_full_access" on %I;', t);
    execute format('drop policy if exists "admin_full_access" on %I;', t);
    execute format('drop policy if exists "operario_read" on %I;', t);
    execute format(
      'create policy "admin_full_access" on %I for all to authenticated using (is_staff()) with check (is_staff());',
      t
    );
    execute format('create policy "operario_read" on %I for select to authenticated using (true);', t);
  end loop;
end $$;

-- El operativo puede marcar una obra como "finalizada" solo si ya adjuntó
-- al menos 3 fotos de evidencia; para cualquier otro cambio de estado no
-- hay restricción de fotos.
drop policy if exists "operativo_update_estado" on obras;
create policy "operativo_update_estado" on obras for update to authenticated
  using (my_role() = 'operativo')
  with check (
    my_role() = 'operativo'
    and (estado <> 'finalizada' or (select count(*) from obra_evidencias where obra_id = obras.id) >= 3)
  );

alter table obra_evidencias enable row level security;
drop policy if exists "staff_full_access" on obra_evidencias;
create policy "staff_full_access" on obra_evidencias for all to authenticated using (is_staff()) with check (is_staff());
drop policy if exists "read_all" on obra_evidencias;
create policy "read_all" on obra_evidencias for select to authenticated using (true);
drop policy if exists "operativo_insert" on obra_evidencias;
create policy "operativo_insert" on obra_evidencias for insert to authenticated
  with check (my_role() = 'operativo' and created_by = auth.uid());
drop policy if exists "operativo_delete_own" on obra_evidencias;
create policy "operativo_delete_own" on obra_evidencias for delete to authenticated
  using (my_role() = 'operativo' and created_by = auth.uid());

alter table facturas_compra enable row level security;
drop policy if exists "team_full_access" on facturas_compra;
drop policy if exists "admin_full_access" on facturas_compra;
create policy "admin_full_access" on facturas_compra for all to authenticated using (is_staff()) with check (is_staff());
drop policy if exists "operario_select_own" on facturas_compra;
create policy "operario_select_own" on facturas_compra for select to authenticated using (created_by = auth.uid());
drop policy if exists "operario_insert" on facturas_compra;
create policy "operario_insert" on facturas_compra for insert to authenticated with check (created_by = auth.uid());
drop policy if exists "operario_update_own" on facturas_compra;
create policy "operario_update_own" on facturas_compra for update to authenticated using (created_by = auth.uid()) with check (created_by = auth.uid());
drop policy if exists "operario_delete_own" on facturas_compra;
create policy "operario_delete_own" on facturas_compra for delete to authenticated using (created_by = auth.uid());

alter table factura_compra_lineas enable row level security;
drop policy if exists "team_full_access" on factura_compra_lineas;
drop policy if exists "compra_lineas_access" on factura_compra_lineas;
create policy "compra_lineas_access" on factura_compra_lineas for all to authenticated
  using (exists (
    select 1 from facturas_compra fc
    where fc.id = factura_compra_lineas.factura_compra_id and (is_staff() or fc.created_by = auth.uid())
  ))
  with check (exists (
    select 1 from facturas_compra fc
    where fc.id = factura_compra_lineas.factura_compra_id and (is_staff() or fc.created_by = auth.uid())
  ));

-- incidencias: admin/directivo todo; el operativo ve todas, crea las suyas
-- y edita/borra solo las suyas.
alter table incidencias enable row level security;
drop policy if exists "team_full_access" on incidencias;
drop policy if exists "admin_full_access" on incidencias;
create policy "admin_full_access" on incidencias for all to authenticated using (is_staff()) with check (is_staff());
drop policy if exists "operativo_select_all" on incidencias;
create policy "operativo_select_all" on incidencias for select to authenticated using (my_role() = 'operativo');
drop policy if exists "operativo_insert" on incidencias;
create policy "operativo_insert" on incidencias for insert to authenticated with check (my_role() = 'operativo' and created_by = auth.uid());
drop policy if exists "operativo_update_own" on incidencias;
create policy "operativo_update_own" on incidencias for update to authenticated using (my_role() = 'operativo' and created_by = auth.uid()) with check (my_role() = 'operativo' and created_by = auth.uid());
drop policy if exists "operativo_delete_own" on incidencias;
create policy "operativo_delete_own" on incidencias for delete to authenticated using (my_role() = 'operativo' and created_by = auth.uid());

-- ---------------------------------------------------------------------------
-- STORAGE: bucket privado para los adjuntos de facturas (PDF/foto) y otro
-- para los respaldos semanales (solo lectura para admin).
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public)
values ('documentos', 'documentos', false)
on conflict (id) do nothing;

drop policy if exists "eh_team_read_documentos" on storage.objects;
create policy "eh_team_read_documentos" on storage.objects
  for select to authenticated
  using (bucket_id = 'documentos');

drop policy if exists "eh_team_write_documentos" on storage.objects;
create policy "eh_team_write_documentos" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'documentos');

drop policy if exists "eh_team_update_documentos" on storage.objects;
create policy "eh_team_update_documentos" on storage.objects
  for update to authenticated
  using (bucket_id = 'documentos');

drop policy if exists "eh_team_delete_documentos" on storage.objects;
create policy "eh_team_delete_documentos" on storage.objects
  for delete to authenticated
  using (bucket_id = 'documentos');

insert into storage.buckets (id, name, public)
values ('respaldos', 'respaldos', false)
on conflict (id) do nothing;

drop policy if exists "eh_admin_read_respaldos" on storage.objects;
create policy "eh_admin_read_respaldos" on storage.objects
  for select to authenticated
  using (bucket_id = 'respaldos' and is_admin());

-- ---------------------------------------------------------------------------
-- REALTIME: publicar cambios de todas las tablas para que el equipo vea
-- las actualizaciones de los demás en vivo (móvil y escritorio a la vez).
-- ---------------------------------------------------------------------------
do $$
declare
  t text;
begin
  for t in select unnest(array[
    'clientes','obras','obra_evidencias','personal','facturas_venta','facturas_compra',
    'factura_compra_lineas','entregas_efectivo','abonos','nominas','presupuestos','presupuesto_lineas',
    'incidencias','perfiles','servicios'
  ])
  loop
    begin
      execute format('alter publication supabase_realtime add table %I;', t);
    exception when duplicate_object then
      null;
    end;
  end loop;
end $$;
