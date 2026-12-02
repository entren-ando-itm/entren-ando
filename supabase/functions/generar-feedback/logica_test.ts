// Pruebas de generar-feedback (ENT-113). Correr con:
//   deno test supabase/functions/generar-feedback
import { assert, assertEquals, assertThrows } from 'jsr:@std/assert@1';
import {
  armarMensaje,
  bloquearInmediato,
  calcularPeriodo,
  cambioDePeso,
  compararPeriodos,
  detectarPatrones,
  edadEn,
  estimarNecesidades,
  periodoAnterior,
  resumirComidas,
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
    'Molestia en el hombro', 'profesional de la salud', 'Usa SOLO los datos', '"titular"']) {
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

Deno.test('bloquearInmediato: 1 al día, 3 para el demo', () => {
  assertEquals(bloquearInmediato(0), false);
  assertEquals(bloquearInmediato(1), true);
  assertEquals(bloquearInmediato(2, true), false);
  assertEquals(bloquearInmediato(3, true), true);
});

Deno.test('periodoAnterior: mismo largo, justo antes', () => {
  assertEquals(periodoAnterior({ tipo: 'semanal', inicio: '2026-11-23', fin: '2026-11-29' }),
    { tipo: 'semanal', inicio: '2026-11-16', fin: '2026-11-22' });
  assertEquals(periodoAnterior({ tipo: 'mensual', inicio: '2026-11-01', fin: '2026-11-30' }),
    { tipo: 'mensual', inicio: '2026-10-02', fin: '2026-10-31' });
});

Deno.test('compararPeriodos: días, volumen y ejercicios que subieron', () => {
  const c = compararPeriodos(
    { verde: 4, naranja: 0, azul: 3, gris: 0 },
    { verde: 2, naranja: 1, azul: 3, gris: 1 },
    [serie('2026-11-24', 62.5), serie('2026-11-24', 40, 10, 2, 'Remo')],
    [serie('2026-11-17', 60), serie('2026-11-17', 40, 10, 2, 'Remo')],
  );
  assertEquals(c.completos, [2, 4]);
  assertEquals(c.parciales, [1, 0]);
  assertEquals(c.volumen_kg, [1000, 1025]);
  assertEquals(c.subieron, [{ nombre: 'Press de banca', antes: 60, ahora: 62.5 }]);
});

Deno.test('detectarPatrones: 3 de 4 semanas sí, 2 de 4 (mala racha) no', () => {
  // Jueves: 5, 12, 19 y 26 de noviembre de 2026.
  const tres = [{ fecha: '2026-11-26', estado: 'completa' as const }];
  assertEquals(detectarPatrones(tres, [4], '2026-11-29'),
    ['El jueves quedó parcial o sin registro 3 de las últimas 4 semanas']);
  const dos = [{ fecha: '2026-11-26', estado: 'completa' as const }, { fecha: '2026-11-12', estado: 'completa' as const }];
  assertEquals(detectarPatrones(dos, [4], '2026-11-29'), []);
});

Deno.test('resumirComidas: promedio por día con registro', () => {
  const r = resumirComidas([
    { fecha: '2026-11-24', calorias: 1000, proteinas_g: 50, carbohidratos_g: 100, grasas_g: 30 },
    { fecha: '2026-11-24', calorias: 800, proteinas_g: 40, carbohidratos_g: 80, grasas_g: 20 },
    { fecha: '2026-11-25', calorias: 2000, proteinas_g: 100, carbohidratos_g: 200, grasas_g: 60 },
  ]);
  assertEquals(r, { dias_con_registro: 2, calorias: 1900, proteinas_g: 95, carbohidratos_g: 190, grasas_g: 55 });
  assertEquals(resumirComidas([]), null);
});

Deno.test('estimarNecesidades: Mifflin-St Jeor por objetivo y proteína por kg', () => {
  // Hombre, 75 kg, 175 cm, 25 años, 4 días: basal 1723.75 × 1.55 = 2671.8 → 2670 kcal.
  assertEquals(estimarNecesidades({ peso_kg: 75, estatura_cm: 175, edad: 25, sexo: 'masculino', dias_por_semana: 4 }),
    { calorias: 2670, proteina_min_g: 120, proteina_max_g: 165 });
  const perdida = estimarNecesidades({ peso_kg: 75, estatura_cm: 175, edad: 25, sexo: 'masculino', dias_por_semana: 4, objetivo: 'perdida_grasa' });
  assertEquals(perdida?.calorias, 2270);
  assertEquals(estimarNecesidades({ peso_kg: 75, estatura_cm: null, dias_por_semana: 4 }), null);
});

Deno.test('cambioDePeso y edadEn', () => {
  assertEquals(cambioDePeso([{ fecha: '2026-11-25', peso_kg: 74.2 }, { fecha: '2026-11-02', peso_kg: 75 }], '2026-11-01'),
    { antes: 75, ahora: 74.2, desde: '2026-11-02' });
  assertEquals(cambioDePeso([{ fecha: '2026-11-25', peso_kg: 74.2 }], '2026-11-01'), null);
  assertEquals(edadEn('2005-12-01', '2026-11-30'), 20);
  assertEquals(edadEn('2005-11-30', '2026-11-30'), 21);
});

Deno.test('construirPrompt: lleva comparación, patrones, comida y la regla de no exagerar', () => {
  const p = construirPrompt(datos({
    comparacion: { completos: [2, 4], parciales: [1, 0], volumen_kg: [1000, 1025], subieron: [] },
    patrones: [],
    comidas: null,
    necesidades: { calorias: 2750, proteina_min_g: 120, proteina_max_g: 165 },
  }));
  for (const texto of ['días completos 2 → 4', 'Patrones (3 o más semanas): ninguno', 'no registró comidas',
    'de 120 a 165 g de proteína', 'Un caso aislado no es un patrón', 'Nunca des dietas',
    'peso total levantado 1000 → 1025 kg (+25 kg)', 'Nunca digas "volumen"']) {
    assert(p.includes(texto), `falta: ${texto}`);
  }
});

Deno.test('armarMensaje: titular, logros y sugerencias con su tipo', () => {
  const m = armarMensaje({
    titular: 'Vas arrancando: 2 entrenamientos contra 0 la semana pasada.',
    logros: ['Registraste 2 días.'],
    sugerencias: [{ tipo: 'comida', texto: 'Registra tus comidas 3 días.' }, { tipo: 'otro', texto: 'Termina 1 día completo.' }],
  });
  assertEquals(m, [
    'Vas arrancando: 2 entrenamientos contra 0 la semana pasada.',
    '## Lo que hiciste bien',
    '- Registraste 2 días.',
    '## Para la próxima',
    '- [comida] Registra tus comidas 3 días.',
    '- [entrenamiento] Termina 1 día completo.',
  ].join('\n'));
  assertThrows(() => armarMensaje({ titular: '', logros: [], sugerencias: [] }), ErrorFeedback);
});

Deno.test('leerMensaje: lee la respuesta nueva', () => {
  assertEquals(leerMensaje('{"titular":"Buena semana.","logros":[],"sugerencias":[]}'), 'Buena semana.');
});

Deno.test('lineasExtra: con volumen 0 kg no lo menciona', () => {
  const l = construirPrompt(datos({ comparacion: { completos: [0, 0], parciales: [0, 2], volumen_kg: [0, 0], subieron: [] } }));
  assert(!l.includes('levantado 0 → 0 kg'));
  assert(l.includes('parciales 0 → 2.'));
});

Deno.test('detectarPatrones: no cuenta semanas de antes de empezar a usar la app', () => {
  // Empezó el 26 de noviembre: solo hay 1 jueves desde entonces, no hay patrón.
  assertEquals(detectarPatrones([], [4], '2026-11-29', '2026-11-26'), []);
});
