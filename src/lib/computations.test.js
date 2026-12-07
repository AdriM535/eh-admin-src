import { describe, it, expect } from 'vitest';
import { computeAll } from './computations.js';

// `data` mínimo con todas las colecciones que espera computeAll — un objeto
// vacío haría que algunos .filter()/.map() internos fallen sobre undefined.
function baseData(overrides = {}) {
  return {
    clientes: [], obras: [], personal: [], facturasVenta: [], facturasCompra: [],
    facturaCompraLineas: [], abonos: [], nominas: [], presupuestos: [], presupuestoLineas: [],
    incidencias: [], entregasEfectivo: [], servicios: [], obraEvidencias: [],
    ...overrides,
  };
}

describe('obraStats: totalPresupuestado', () => {
  it('solo suma presupuestos ACEPTADOS vinculados a la obra, no borradores ni de otras obras', () => {
    const data = baseData({
      obras: [{ id: 'o1', estado: 'activa' }],
      presupuestos: [
        { id: 'p1', obraId: 'o1', estado: 'aceptado', total: 1000 },
        { id: 'p2', obraId: 'o1', estado: 'borrador', total: 5000 }, // no cuenta: no aceptado
        { id: 'p3', obraId: 'otra-obra', estado: 'aceptado', total: 2000 }, // no cuenta: otra obra
      ],
    });
    const { obrasConStats } = computeAll(data);
    const o1 = obrasConStats.find((o) => o.id === 'o1');
    expect(o1.stats.totalPresupuestado).toBe(1000);
  });

  it('es 0 cuando la obra no tiene ningún presupuesto aceptado', () => {
    const data = baseData({ obras: [{ id: 'o1', estado: 'activa' }] });
    const { obrasConStats } = computeAll(data);
    expect(obrasConStats[0].stats.totalPresupuestado).toBe(0);
  });
});

describe('obraStats: margen se calcula sobre base imponible (sin IVA), no sobre el total', () => {
  it('usa baseImponible de la venta y cantidad×precioUnitario (sin IVA) de las líneas de compra', () => {
    const data = baseData({
      obras: [{ id: 'o1', estado: 'finalizada' }],
      facturasVenta: [
        // Total 1210 € con 21% de IVA -> base imponible real 1000 €
        { id: 'v1', obraId: 'o1', total: 1210, baseImponible: 1000, tipoIva: 21, cobrado: true },
      ],
      facturasCompra: [{ id: 'c1', obraId: 'o1', total: 242 }], // 200 € base + 21% IVA, según su línea
      facturaCompraLineas: [
        { id: 'l1', facturaCompraId: 'c1', cantidad: 1, precioUnitario: 200, tasaIva: 21, importe: 242 },
      ],
    });
    const { obrasConStats } = computeAll(data);
    const s = obrasConStats.find((o) => o.id === 'o1').stats;
    // Facturado/Gastos siguen mostrando el total CON IVA, sin cambios.
    expect(s.totalFacturado).toBe(1210);
    expect(s.totalCompras).toBe(242);
    // El margen usa las bases imponibles: 1000 - 200 = 800, no 1210 - 242.
    expect(s.margen).toBe(800);
  });

  it('sin desglose de IVA (factura antigua sin baseImponible ni líneas), usa el total como aproximación y marca el margen como estimado', () => {
    const data = baseData({
      obras: [{ id: 'o1', estado: 'finalizada' }],
      facturasVenta: [{ id: 'v1', obraId: 'o1', total: 1000, cobrado: true }], // sin baseImponible
      facturasCompra: [{ id: 'c1', obraId: 'o1', total: 300 }], // sin líneas
    });
    const { obrasConStats } = computeAll(data);
    const s = obrasConStats.find((o) => o.id === 'o1').stats;
    expect(s.margen).toBe(700); // 1000 - 300, como aproximación
    expect(s.margenEstimado).toBe(true);
  });

  it('una obra activa (no finalizada) siempre se marca como estimada, aunque el IVA esté bien desglosado', () => {
    const data = baseData({
      obras: [{ id: 'o1', estado: 'activa' }],
      facturasVenta: [{ id: 'v1', obraId: 'o1', total: 1210, baseImponible: 1000, cobrado: true }],
    });
    const { obrasConStats } = computeAll(data);
    expect(obrasConStats[0].stats.margenEstimado).toBe(true);
  });
});

describe('obraStats: sinGastosAsignados', () => {
  it('es true cuando la obra facturó pero no tiene ningún gasto directo ni indirecto vinculado', () => {
    const data = baseData({
      obras: [{ id: 'o1', estado: 'finalizada' }],
      facturasVenta: [{ id: 'v1', obraId: 'o1', total: 1000, baseImponible: 1000, cobrado: true }],
    });
    const { obrasConStats } = computeAll(data);
    const s = obrasConStats.find((o) => o.id === 'o1').stats;
    expect(s.sinGastosAsignados).toBe(true);
    // El margen sin gastos sale igual al facturado: no debe leerse como resultado real.
    expect(s.margen).toBe(1000);
  });

  it('es false en cuanto hay al menos una factura de compra vinculada a la obra', () => {
    const data = baseData({
      obras: [{ id: 'o1', estado: 'finalizada' }],
      facturasVenta: [{ id: 'v1', obraId: 'o1', total: 1000, baseImponible: 1000, cobrado: true }],
      facturasCompra: [{ id: 'c1', obraId: 'o1', total: 200 }],
    });
    const { obrasConStats } = computeAll(data);
    expect(obrasConStats.find((o) => o.id === 'o1').stats.sinGastosAsignados).toBe(false);
  });
});

describe('rentabilidadPorCliente', () => {
  it('solo cuenta obras finalizadas cuyo cierre cae en el año pedido, agrupadas por cliente', () => {
    const data = baseData({
      clientes: [{ id: 'cl1', nombre: 'Cliente Uno' }],
      obras: [
        { id: 'o1', clienteId: 'cl1', estado: 'finalizada', fechaFin: '2026-05-10' },
        { id: 'o2', clienteId: 'cl1', estado: 'finalizada', fechaFin: '2025-05-10' }, // otro año: no cuenta
        { id: 'o3', clienteId: 'cl1', estado: 'activa', fechaFin: '2026-06-01' }, // no finalizada: no cuenta
      ],
      facturasVenta: [
        { id: 'v1', obraId: 'o1', total: 1210, baseImponible: 1000, cobrado: true },
        { id: 'v2', obraId: 'o2', total: 1000, baseImponible: 1000, cobrado: true },
      ],
    });
    const { rentabilidadPorCliente } = computeAll(data);
    const filas = rentabilidadPorCliente(2026);
    expect(filas).toHaveLength(1);
    expect(filas[0].numObras).toBe(1);
    expect(filas[0].ingresos).toBe(1000);
  });

  it('no muestra margen (lo deja en null) mientras ninguna obra del cliente tenga gastos asignados', () => {
    const data = baseData({
      clientes: [{ id: 'cl1', nombre: 'Cliente Uno' }],
      obras: [{ id: 'o1', clienteId: 'cl1', estado: 'finalizada', fechaFin: '2026-05-10' }],
      facturasVenta: [{ id: 'v1', obraId: 'o1', total: 1000, baseImponible: 1000, cobrado: true }],
    });
    const { rentabilidadPorCliente } = computeAll(data);
    expect(rentabilidadPorCliente(2026)[0].margen).toBeNull();
  });
});

describe('statsForMonth: cobrosPorMetodo solo cuenta ventas realmente cobradas', () => {
  it('no incluye facturas emitidas pero pendientes de cobro', () => {
    const data = baseData({
      facturasVenta: [
        { id: 'v1', fechaExpedicion: '2026-03-10', total: 500, cobrado: true, metodoCobro: 'cuenta' },
        { id: 'v2', fechaExpedicion: '2026-03-15', total: 300, cobrado: false, metodoCobro: 'cuenta' }, // pendiente: no debe contar como "cobro"
      ],
    });
    const { statsForMonth } = computeAll(data);
    const ms = statsForMonth('2026-03');
    expect(ms.ventasCobradasMes).toHaveLength(1);
    expect(ms.cobrosPorMetodo.cuenta).toBe(500);
    // "facturado"/"ingresos" siguen contando lo emitido, cobrado o no —
    // es un dato distinto, no debe confundirse con "cobros".
    expect(ms.facturado).toBe(800);
  });
});
