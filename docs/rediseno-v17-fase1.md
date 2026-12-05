# Rediseño con base en V17 — Fase 1: reconocimiento y mapa

Rama: `claude/rediseno-v17-fase1`. Nada de esto se ha desplegado a producción.

Este documento es el resultado de la Fase 1 que pediste: revisar la app actual,
revisar el Excel `Estructuras_Humanizadoras_Administracion_2026_V17.xlsx`, y
dejar un mapa de qué ya existe, qué falta y qué decisiones necesito que
confirmes antes de tocar nada en producción.

**Resumen en una frase:** el Excel V17 es, en la práctica, un sistema contable
completo (tesorería banco/caja, conciliación, proyección de viabilidad). La
app ya cubre bien presupuestos/obras/facturas/nóminas, pero **no tiene ningún
módulo de Banco ni de Caja todavía** — eso es, con diferencia, lo más grande
de todo lo que pides, y no es realista construirlo y probarlo de un solo golpe.
Por eso propongo un plan por fases (más abajo) y te pido que confirmes por
dónde seguimos.

---

## 1. Qué hay en la V17

8 hojas: `Dashboard`, `Obras`, `Gastos reales`, `Banco`, `Caja`, `Listas`,
`Cálculos`, `Personal`. **No hay hoja de Presupuestos** en la V17 — confirma
que presupuestos sigue siendo un proceso propio de la app, no algo a migrar
desde Excel.

| Hoja V17 | Filas reales | Contenido |
|---|---|---|
| Obras | 166 | Una fila por obra/encargo: cliente, tipo A/B, base/IVA/total, facturación, cobro, pendiente, gastos asignados, margen |
| Gastos reales | 600 | Registro de compras estilo AEAT: proveedor, base, IVA, retención, estado de pago, medio de pago, vínculo opcional a obra y a un movimiento de banco |
| Banco | 590 | Ledger de la cuenta Caixa: entrada/salida, saldo, clasificación, vínculo opcional a obra (solo cobros), estado de conciliación |
| Caja | ~20 | Ledger de efectivo + saldo inicial/teórico/contado + diferencia de arqueo |
| Listas | — | Catálogos (clientes, estados, tipos) + parámetros clave (ver abajo) |
| Cálculos | — | Hoja auxiliar de fórmulas que alimenta el Dashboard |
| Personal | 1 empleado con datos | Nombre, fecha de entrada, días de vacaciones, disfrutadas (rango de fechas), pendientes |
| Dashboard | — | KPIs del período + 4 bloques de análisis (ver §5) |

### Parámetros de `Listas` (hoja de configuración)

```
IVA para obras tipo A: 21%
IVA para obras tipo B: 0%
Días para considerar un cobro vencido: 60
Saldo inicial de caja / Caixa al empezar el año
Saldo confirmado de Caixa según el banco + fecha de ese saldo
Incluir "Impuestos y administración" del banco en el gasto: Sí/No
```

**Hallazgo importante:** la V17 confirma que **Tipo B = sin factura, 0% IVA**,
exactamente el mismo concepto que ya existe en la app como `en_b` en
`facturas_venta` y `abonos`. No hay que inventar nada nuevo aquí, solo unificar
el nombre ("Tipo A/B" en obras ↔ `en_b` en facturas) y mover esos porcentajes
(21% / 0%) a una tabla de configuración en vez de dejarlos fijos en el código.

---

## 2. Qué ya existe en la app (y coincide con lo que pides)

Repasé el código actual contra tu petición punto por punto:

- **El número de presupuesto es texto libre**, no autogenerado (`numero text`
  en el esquema, campo de texto libre en el formulario con placeholder
  `PRE-2026-001`). Confirma exactamente lo que describes.
- **Vincular presupuesto aceptado → obra ya es idempotente.** Revisé
  `savePresupuesto`: si el presupuesto ya tiene una obra vinculada, vuelve a
  guardar sobre la misma obra (no crea otra) aunque repitas la acción. Si no
  tiene obra y se marca "aceptado", crea una. Esto ya cumple con "repetir la
  acción debe devolver la misma obra sin crear otra" — no hace falta tocarlo,
  solo confirmarlo con una prueba real antes de dar por bueno.
- **Estado comercial, avance de obra y estado de cobro ya son campos
  independientes**: `presupuestos.estado` (borrador/enviado/aceptado/rechazado),
  `obras.estado` (presupuesto/activa/finalizada/cancelada), y el cobro vive en
  `facturas_venta.cobrado` / `obras.cobrada`. Ya están separados como pides.
- **El guardado de presupuesto SÍ tiene el defecto que describes**: guarda la
  cabecera, y luego en una operación aparte borra todas las líneas y las
  vuelve a insertar (`useData.js`, función `savePresupuesto`). Si la segunda
  operación falla a mitad, el presupuesto queda con la cabecera nueva pero sin
  líneas. Esto hay que arreglarlo con una función de Postgres transaccional
  (ya usamos ese patrón para facturas de compra, migration_013 — aquí es
  replicar el mismo enfoque).
- **Nóminas en bruto (IRPF, SS empleado/empresa, coste empresa)** ya están
  implementadas (migration_015), así que el "coste de personal" del Dashboard
  nuevo puede apoyarse en eso directamente.

## 3. Lo que falta (de más pequeño a más grande)

| Área | Qué falta | Tamaño |
|---|---|---|
| Presupuestos | Consecutivo automático por año + guardado transaccional (cabecera+líneas en una sola operación) | Pequeño-medio |
| Obras | Campo "Tipo A/B" explícito, enum de estado de pago (Pendiente/Parcial/Pagado/No aplica), "Sin gastos asignados" cuando no hay gastos vinculados | Pequeño |
| Gastos reales | `facturas_compra` no tiene base imponible/IVA/retención como campos de cabecera (hoy solo hay un `total` por factura, calculado de las líneas) — hay que añadirlos para que cuadren con el modelo fiscal de la V17 | Medio |
| Personal | Vacaciones: sin control de días acumulados/disfrutados/pendientes hoy | Medio |
| **Banco y Caja** | **No existe ningún módulo de tesorería en la app hoy.** Hay que crear desde cero: tabla de movimientos (banco y caja), clasificación, conciliación, traspasos internos banco↔caja, vínculo con facturas de compra y nóminas para no duplicar gasto | **Grande** |
| Dashboard | Los 4 bloques de análisis de la V17 (ingresos/gastos con IVA desglosado, flujo de caja banco+caja, proyección de viabilidad, resultado real A/B) no existen hoy; dependen de que Banco/Caja existan primero | **Grande (depende de Banco/Caja)** |
| Importador | Simulación sin escrituras (dry-run), con reporte de ambigüedades, repetible sin duplicar | Medio, pero depende de qué se esté importando |

El módulo de **Banco y Caja** es el bloque que de verdad cambia el tamaño del
proyecto: todo lo demás son extensiones de lo que ya existe, pero tesorería es
una funcionalidad nueva, con dinero real y conciliación, que hay que diseñar,
construir y probar con mucho cuidado antes de que la uses para llevar la
contabilidad de verdad.

## 4. Decisiones que necesito que confirmes (no son técnicas, son tuyas)

1. **Convención del consecutivo de presupuestos.** No tengo acceso directo a
   tu base de datos en este entorno — necesito que corras esta consulta (de
   solo lectura, no cambia nada) en el SQL Editor de Supabase y me pegues el
   resultado aquí en el chat:

   ```sql
   select
     numero,
     fecha,
     count(*) as veces_repetido
   from presupuestos
   group by numero, fecha
   order by fecha desc nulls last;
   ```

   Con eso veo cuántos presupuestos tienen número, en qué formato, si hay
   huecos o duplicados, y decidimos si el consecutivo arranca donde se quedó
   el papel/PDF más alto que me mencionas (`PRE-2026-0251`) o si arranca de
   cero porque la numeración real vive fuera de la app.

2. **Tratamiento fiscal A/B.** Esto no es una decisión de programación: antes
   de automatizar "Tipo B → 0% IVA, no se declara", quiero que confirmes que
   es así como lo maneja tu gestoría, porque una vez esté automatizado en el
   Dashboard y los cálculos, cualquier error de criterio se repite en todos
   los números.

3. **Por dónde empezamos.** Dado el tamaño de "Banco y Caja", te propongo
   construir en este orden — pero puedes cambiarlo:

   1. Presupuestos: consecutivo + guardado transaccional (bajo riesgo, ya está
      bien definido, no depende de nada más).
   2. Obras: Tipo A/B + estado de pago + "Sin gastos asignados".
   3. Gastos reales: base/IVA/retención en facturas de compra.
   4. Banco y Caja (el módulo nuevo).
   5. Personal: vacaciones.
   6. Dashboard unificado (depende de que 1-5 existan).
   7. Importador con simulación + pruebas de extremo a extremo + checklist de
      paso a producción.

## 5. Lo que pediste para el final de todo el proyecto

Todo lo de "entrega el código funcional, las migraciones versionadas, el
importador con simulación, los resultados de las pruebas... antes de aplicar
cambios en producción preséntame la evidencia de que se conservan todos los
presupuestos y los saldos cuadran" se mantiene como criterio de cierre de
**cada fase**, no solo del final: cada fase que construya te la voy a entregar
en esta rama de pruebas con su propia evidencia (antes/después, conteos,
pantallazos) para que la autorices antes de pasar a producción y antes de
seguir con la fase siguiente.
