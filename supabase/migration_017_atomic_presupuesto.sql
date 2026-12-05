-- ---------------------------------------------------------------------------
-- Guardado atómico de presupuestos (cabecera + líneas), igual patrón que
-- migration_013 para facturas de compra.
--
-- Antes, el frontend hacía pasos sueltos: guardar cabecera, borrar líneas
-- antiguas, insertar líneas nuevas. Si el paso de borrar/insertar fallaba a
-- mitad de camino, la cabecera quedaba guardada (con el total nuevo) pero
-- las líneas podían quedar vacías o a medias.
--
-- Esta función hace cabecera + líneas en una sola llamada, que Postgres
-- ejecuta como una única transacción: si algo falla, no queda nada a medias
-- y el presupuesto anterior sigue completo.
--
-- SECURITY INVOKER (por defecto): la función corre con los permisos del
-- usuario que la llama, así que las políticas RLS de presupuestos y
-- presupuesto_lineas se siguen aplicando igual que si se hicieran los
-- inserts/updates directamente desde el frontend.
-- ---------------------------------------------------------------------------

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

  -- Solo se insertan las líneas con concepto: coherente con lo que ya hacía
  -- el frontend.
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
