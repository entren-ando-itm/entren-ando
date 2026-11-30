// Pruebas de generar-feedback (ENT-113). Correr con:
//   deno test supabase/functions/generar-feedback
import { assert, assertEquals, assertThrows } from 'jsr:@std/assert@1';
import {
  bloquearInmediato,
  calcularPeriodo,
  construirPrompt,
  contarDias,
  diaSemanaDe,
  type DatosFeedback,
  detectarEstancamiento,
  ErrorFeedback,
  fechaCdmx,
  leerMensaje,
  lunesDe,
  resumirEjercicios,
  type SerieDato,
  sinEntrenos,
} from './logica.ts';

const serie = (fecha: string, peso_kg: number, repeticiones = 10, id = 1, nombre = 'Press de banca'): SerieDato =>
  ({ fecha, id_ejercicio: id, nombre_oficial: nombre, peso_kg, repeticiones });

Deno.test('fechaCdmx: las 3:00 UTC todavía es el día anterior en Ciudad de México', () => {
  assertEquals(fechaCdmx(new Date('2026-12-01T03:00:00Z')), '2026-11-30');
  assertEquals(fechaCdmx(new Date('2026-12-01T12:00:00Z')), '2026-12-01');
});

Deno.test('lunesDe: regresa el lunes de esa semana', () => {
  assertEquals(lunesDe('2026-11-30'), '2026-11-30'); // lunes
  assertEquals(lunesDe('2026-12-06'), '2026-11-30'); // domingo
});

Deno.test('calcularPeriodo programado: semana pasada (lunes a domingo) y mes pasado', () => {
  assertEquals(calcularPeriodo('semanal', '2026-11-30', 'programado'),
    { tipo: 'semanal', inicio: '2026-11-23', fin: '2026-11-29' });
  assertEquals(calcularPeriodo('mensual', '2026-12-01', 'programado'),
    { tipo: 'mensual', inicio: '2026-11-01', fin: '2026-11-30' });
  assertEquals(calcularPeriodo('mensual', '2026-03-01', 'programado'),
    { tipo: 'mensual', inicio: '2026-02-01', fin: '2026-02-28' });
});

Deno.test('calcularPeriodo ahora (demo): últimos 7 o 30 días hasta hoy', () => {
  assertEquals(calcularPeriodo('semanal', '2026-11-29', 'ahora'),
    { tipo: 'semanal', inicio: '2026-11-23', fin: '2026-11-29' });
  assertEquals(calcularPeriodo('mensual', '2026-11-29', 'ahora'),
    { tipo: 'mensual', inicio: '2026-10-31', fin: '2026-11-29' });
});

Deno.test('contarDias: colores, gana la mejor sesión del día y el resto es gris', () => {
  const periodo = calcularPeriodo('semanal', '2026-11-30', 'programado'); // 23 al 29
  const conteo = contarDias(periodo, [
    { fecha: '2026-11-23', estado: 'parcial' },
    { fecha: '2026-11-23', estado: 'completa' },
    { fecha: '2026-11-24', estado: 'parcial' },
    { fecha: '2026-11-25', estado: 'descanso' },
    { fecha: '2026-11-30', estado: 'completa' }, // fuera del periodo
  ]);
  assertEquals(conteo, { verde: 1, naranja: 1, azul: 1, gris: 4 });
});

Deno.test('contarDias con rutina: los días sin sesión que no tocaba entrenar son descanso, no grises', () => {
  const periodo = calcularPeriodo('semanal', '2026-11-30', 'programado'); // lunes 23 a domingo 29
  // Rutina de lunes, miércoles y viernes. Entrenó el lunes; miércoles y viernes sin registro.
  const conteo = contarDias(periodo, [{ fecha: '2026-11-23', estado: 'completa' }], [1, 3, 5]);
  assertEquals(conteo, { verde: 1, naranja: 0, azul: 4, gris: 2 });
  assertEquals(diaSemanaDe('2026-11-23'), 1);
  assertEquals(diaSemanaDe('2026-11-29'), 7);
});

Deno.test('resumirEjercicios: volumen = peso × reps y máximo por semana', () => {
  const r = resumirEjercicios([
    serie('2026-11-23', 60, 10),
    serie('2026-11-25', 62.5, 8),
    serie('2026-11-23', 100, 5, 2, 'Sentadilla con barra'),
  ]);
  assertEquals(r[0].nombre_oficial, 'Press de banca'); // 600 + 500 = 1100 > 500
  assertEquals(r[0].volumen_kg, 1100);
  assertEquals(r[0].max_por_semana, [{ semana: '2026-11-23', peso_kg: 62.5 }]);
});

Deno.test('detectarEstancamiento: mismo peso máximo 3 semanas seguidas', () => {
  const series = [serie('2026-11-10', 60), serie('2026-11-18', 60), serie('2026-11-26', 60)];
  assertEquals(detectarEstancamiento(series, '2026-11-29'), ['Press de banca']);
});

Deno.test('detectarEstancamiento: no si subió de peso, si falta una semana o si es peso corporal', () => {
  assertEquals(detectarEstancamiento([serie('2026-11-10', 60), serie('2026-11-18', 60), serie('2026-11-26', 62.5)], '2026-11-29'), []);
  assertEquals(detectarEstancamiento([serie('2026-11-10', 60), serie('2026-11-26', 60)], '2026-11-29'), []);
  assertEquals(detectarEstancamiento([serie('2026-11-10', 0), serie('2026-11-18', 0), serie('2026-11-26', 0)], '2026-11-29'), []);
});

const datos = (extra: Partial<DatosFeedback> = {}): DatosFeedback => ({
  periodo: { tipo: 'semanal', inicio: '2026-11-23', fin: '2026-11-29' },
  dias_por_semana: 3,
  dias: { verde: 2, naranja: 1, azul: 1, gris: 3 },
  ejercicios: resumirEjercicios([serie('2026-11-23', 60)]),
  estancados: ['Press de banca'],
  comentarios: ['Me sentí cansado'],
  notas_lesiones: 'Molestia en el hombro',
  ...extra,
});

Deno.test('sinEntrenos: solo si no hubo sesiones completas/parciales ni series', () => {
  assertEquals(sinEntrenos(datos()), false);
  assertEquals(sinEntrenos(datos({ dias: { verde: 0, naranja: 0, azul: 2, gris: 5 }, ejercicios: [] })), true);
});

Deno.test('construirPrompt: lleva los datos y las reglas, sin datos personales', () => {
  const p = construirPrompt(datos());
  for (const texto of ['resumen semanal', 'Días completos: 2', 'Press de banca: 600 kg', 'estancados (mismo peso máximo 3 semanas seguidas): Press de banca',
    'Molestia en el hombro', 'profesional de la salud', 'Usa SOLO los datos', '{"mensaje": "..."}']) {
    assert(p.includes(texto), `falta: ${texto}`);
  }
  const vacio = construirPrompt(datos({ ejercicios: [], estancados: [], comentarios: [], notas_lesiones: null }));
  assert(vacio.includes('ninguno') && vacio.includes('Notas de lesiones: ninguna'));
});

Deno.test('leerMensaje: acepta JSON limpio o con ``` y rechaza respuestas vacías', () => {
  assertEquals(leerMensaje('{"mensaje": " ¡Buena semana! "}'), '¡Buena semana!');
  assertEquals(leerMensaje('```json\n{"mensaje":"Hola"}\n```'), 'Hola');
  assertThrows(() => leerMensaje('{"mensaje": ""}'), ErrorFeedback);
  assertThrows(() => leerMensaje('no es json'), ErrorFeedback);
});

Deno.test('bloquearInmediato: máximo 3 generaciones inmediatas al día', () => {
  assertEquals(bloquearInmediato(2), false);
  assertEquals(bloquearInmediato(3), true);
});
