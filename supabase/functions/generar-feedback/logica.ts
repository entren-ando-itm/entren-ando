// Lógica de generar-feedback (ENT-68 / ENT-113): sin red ni base de datos,
// para probarla con `deno test`. index.ts la conecta con Supabase y Gemini.
//
// Decisiones del PO (29 de noviembre):
// - El estancamiento lo calcula este código, no Gemini (Gemini solo redacta).
// - En la generación inmediata (demo) se analiza "hasta hoy" según el plan.
// - Máximo 3 generaciones inmediatas al día por usuario.

export type TipoPeriodo = 'semanal' | 'mensual';
export type EstadoSesion = 'completa' | 'parcial' | 'descanso';

/** Fechas en formato 'AAAA-MM-DD' (hora de Ciudad de México). */
export interface Periodo {
  tipo: TipoPeriodo;
  inicio: string;
  fin: string;
}

/** Una sesión del periodo (sesion_entrenamiento con eliminado = false). */
export interface SesionDato {
  fecha: string;
  estado: EstadoSesion;
  comentario?: string | null;
}

/** Una serie hecha (serie + registro_ejercicio + sesion + ejercicio). */
export interface SerieDato {
  fecha: string;
  id_ejercicio: number;
  /** Nombre que ve el usuario: su alias si tiene, si no el nombre oficial. */
  nombre_oficial: string;
  peso_kg: number;
  repeticiones: number;
}

export interface ConteoDias {
  verde: number; // completa
  naranja: number; // parcial
  azul: number; // descanso
  gris: number; // sin registro
}

export interface ResumenEjercicio {
  id_ejercicio: number;
  nombre_oficial: string;
  /** Suma de peso × repeticiones en el periodo, en kg. */
  volumen_kg: number;
  /** Peso máximo por semana (lunes de esa semana → kg), en orden. */
  max_por_semana: { semana: string; peso_kg: number }[];
}

/** Todo lo que necesita el prompt, ya calculado. */
export interface DatosFeedback {
  periodo: Periodo;
  dias_por_semana: number;
  dias: ConteoDias;
  ejercicios: ResumenEjercicio[];
  estancados: string[]; // nombres oficiales
  comentarios: string[];
  notas_lesiones?: string | null;
}

export class ErrorFeedback extends Error {
  constructor(readonly estado: number, mensaje: string) {
    super(mensaje);
  }
}

export const MENSAJES = {
  sinSesion: 'Inicia sesión para generar tu feedback.',
  limiteHoy: 'Ya generaste 3 feedbacks hoy. Intenta mañana.',
  cuota: 'Se acabó la cuota gratuita de la IA por ahora. Intenta más tarde.',
  sinRespuesta: 'La IA no respondió a tiempo. Intenta de nuevo.',
  respuestaRara: 'La IA respondió algo que no se pudo leer. Intenta de nuevo.',
  noConfigurada: 'La IA no está configurada en el servidor. Avísale al equipo.',
  ocupada: 'La IA está saturada en este momento. Intenta de nuevo en unos minutos.',
} as const;

/** Máximo de generaciones inmediatas (modo demo) por usuario al día. */
export const MAX_INMEDIATOS_DIA = 3;

/** Mensaje fijo cuando no hubo entrenamientos: no se gasta Gemini y no se inventa nada. */
export const MENSAJE_SIN_ENTRENOS = {
  semanal: 'Esta semana no registraste entrenamientos. No pasa nada: lo importante es retomar. ' +
    'Empieza con una sesión corta y ve sumando días poco a poco.',
  mensual: 'Este mes no registraste entrenamientos. Cualquier momento es bueno para retomar: ' +
    'empieza con una o dos sesiones por semana y ve construyendo el hábito.',
} as const;

// ---------------------------------------------------------------- fechas

const DIA_MS = 86_400_000;

/** Fecha 'AAAA-MM-DD' de Ciudad de México (UTC-6 todo el año desde 2022). */
export function fechaCdmx(ahora: Date): string {
  return new Date(ahora.getTime() - 6 * 3_600_000).toISOString().slice(0, 10);
}

const aDate = (f: string) => new Date(`${f}T00:00:00Z`);
const aTexto = (d: Date) => d.toISOString().slice(0, 10);
export const sumarDias = (f: string, n: number) => aTexto(new Date(aDate(f).getTime() + n * DIA_MS));

/** Lunes de la semana de esa fecha. */
export function lunesDe(f: string): string {
  const diaSemana = (aDate(f).getUTCDay() + 6) % 7; // 0 = lunes ... 6 = domingo
  return sumarDias(f, -diaSemana);
}

/** Días entre dos fechas, contando ambas. */
export const diasEntre = (inicio: string, fin: string) =>
  Math.round((aDate(fin).getTime() - aDate(inicio).getTime()) / DIA_MS) + 1;

/**
 * Periodo a analizar.
 * - programado: el periodo anterior cerrado (semana lunes–domingo pasada o mes pasado).
 * - ahora (demo): hasta hoy; semanal = últimos 7 días, mensual = últimos 30 días.
 */
export function calcularPeriodo(tipo: TipoPeriodo, hoy: string, modo: 'programado' | 'ahora'): Periodo {
  if (modo === 'ahora') {
    return { tipo, inicio: sumarDias(hoy, tipo === 'semanal' ? -6 : -29), fin: hoy };
  }
  if (tipo === 'semanal') {
    const inicio = sumarDias(lunesDe(hoy), -7);
    return { tipo, inicio, fin: sumarDias(inicio, 6) };
  }
  const primeroEsteMes = `${hoy.slice(0, 7)}-01`;
  const fin = sumarDias(primeroEsteMes, -1);
  return { tipo, inicio: `${fin.slice(0, 7)}-01`, fin };
}

// ---------------------------------------------------------------- resumen

const PRIORIDAD: Record<EstadoSesion, number> = { completa: 3, parcial: 2, descanso: 1 };

/** Día de la semana de 1 (lunes) a 7 (domingo), igual que `dia_rutina.dia_semana`. */
export const diaSemanaDe = (f: string) => ((aDate(f).getUTCDay() + 6) % 7) + 1;

/**
 * Cuenta los días por color. Si un día tiene varias sesiones, gana la "mejor".
 * [diasEntreno] son los `dia_semana` con entrenamiento del ciclo activo: un día sin
 * sesión que no toca entrenar es descanso (azul), como en el calendario de la app,
 * y solo los que sí tocaban son grises. Sin rutina (undefined), todo día sin sesión es gris.
 */
export function contarDias(periodo: Periodo, sesiones: SesionDato[], diasEntreno?: number[]): ConteoDias {
  const porDia = new Map<string, EstadoSesion>();
  for (const s of sesiones) {
    if (s.fecha < periodo.inicio || s.fecha > periodo.fin) continue;
    const previo = porDia.get(s.fecha);
    if (!previo || PRIORIDAD[s.estado] > PRIORIDAD[previo]) porDia.set(s.fecha, s.estado);
  }
  const conteo: ConteoDias = { verde: 0, naranja: 0, azul: 0, gris: 0 };
  for (const estado of porDia.values()) {
    if (estado === 'completa') conteo.verde++;
    else if (estado === 'parcial') conteo.naranja++;
    else conteo.azul++;
  }
  const total = diasEntre(periodo.inicio, periodo.fin);
  if (diasEntreno === undefined) {
    conteo.gris = total - porDia.size;
    return conteo;
  }
  for (let i = 0; i < total; i++) {
    const fecha = sumarDias(periodo.inicio, i);
    if (porDia.has(fecha)) continue;
    if (diasEntreno.includes(diaSemanaDe(fecha))) conteo.gris++;
    else conteo.azul++;
  }
  return conteo;
}

const redondear = (n: number) => Math.round(n * 100) / 100;

/** Volumen y peso máximo por semana de cada ejercicio, ordenado por volumen. */
export function resumirEjercicios(series: SerieDato[]): ResumenEjercicio[] {
  const mapa = new Map<number, { nombre: string; volumen: number; max: Map<string, number> }>();
  for (const s of series) {
    if (!(s.peso_kg >= 0) || !(s.repeticiones >= 0)) continue;
    const e = mapa.get(s.id_ejercicio) ?? { nombre: s.nombre_oficial, volumen: 0, max: new Map() };
    e.volumen += s.peso_kg * s.repeticiones;
    const semana = lunesDe(s.fecha);
    e.max.set(semana, Math.max(e.max.get(semana) ?? 0, s.peso_kg));
    mapa.set(s.id_ejercicio, e);
  }
  return [...mapa.entries()]
    .map(([id, e]) => ({
      id_ejercicio: id,
      nombre_oficial: e.nombre,
      volumen_kg: redondear(e.volumen),
      max_por_semana: [...e.max.entries()].sort(([a], [b]) => a.localeCompare(b))
        .map(([semana, peso]) => ({ semana, peso_kg: redondear(peso) })),
    }))
    .sort((a, b) => b.volumen_kg - a.volumen_kg);
}

/**
 * Estancamiento (RF-11, CU-08): mismo peso máximo en las 3 semanas que terminan
 * en la semana de [fin]. Necesita las series de las últimas 3 semanas, aunque el
 * periodo sea de una sola. Los ejercicios sin peso (peso corporal, 0 kg) no cuentan.
 */
export function detectarEstancamiento(series: SerieDato[], fin: string): string[] {
  const semanas = [sumarDias(lunesDe(fin), -14), sumarDias(lunesDe(fin), -7), lunesDe(fin)];
  const estancados: string[] = [];
  for (const e of resumirEjercicios(series)) {
    const pesos = semanas.map((s) => e.max_por_semana.find((m) => m.semana === s)?.peso_kg);
    const completo = pesos.every((p) => p !== undefined && p > 0);
    if (completo && pesos.every((p) => Math.abs(p! - pesos[0]!) < 0.01)) estancados.push(e.nombre_oficial);
  }
  return estancados;
}

/** true si no hubo ningún entrenamiento (ni sesiones completas/parciales ni series). */
export const sinEntrenos = (d: DatosFeedback) =>
  d.dias.verde + d.dias.naranja === 0 && d.ejercicios.length === 0;

/** true si ya se usaron las generaciones inmediatas de hoy. */
export const bloquearInmediato = (inmediatosHoy: number) => inmediatosHoy >= MAX_INMEDIATOS_DIA;

// ---------------------------------------------------------------- Gemini

/** Esquema de salida para Gemini (responseSchema). */
export const ESQUEMA_RESPUESTA = {
  type: 'OBJECT',
  properties: { mensaje: { type: 'STRING' } },
  required: ['mensaje'],
};

/** Ejercicios que se mandan como máximo (los de más volumen), para ahorrar tokens. */
const MAX_EJERCICIOS_PROMPT = 12;
/** Largo máximo de comentarios y lesiones que se mandan. */
const MAX_TEXTO = 300;

const recortar = (t: string) => (t.length > MAX_TEXTO ? `${t.slice(0, MAX_TEXTO)}…` : t);

/** Instrucción para Gemini. Solo datos ya resumidos, sin nombre ni correo del usuario. */
export function construirPrompt(d: DatosFeedback): string {
  const ejercicios = d.ejercicios.slice(0, MAX_EJERCICIOS_PROMPT).map((e) =>
    `  - ${e.nombre_oficial}: ${e.volumen_kg} kg; máximos por semana: ` +
    e.max_por_semana.map((m) => `${m.peso_kg}`).join(', ')
  );
  const comentarios = d.comentarios.map((c) => c.trim()).filter(Boolean).slice(0, 5).map(recortar);
  return [
    `Eres un entrenador personal que escribe el resumen ${d.periodo.tipo} de un deportista en una app de gimnasio.`,
    '',
    `DATOS DEL PERIODO (${d.periodo.inicio} a ${d.periodo.fin}):`,
    `- Días completos: ${d.dias.verde}. Parciales: ${d.dias.naranja}. Descanso: ${d.dias.azul}. Días que tocaba entrenar sin registro: ${d.dias.gris}.`,
    `- Días de entrenamiento planeados por semana: ${d.dias_por_semana}.`,
    '- Ejercicios (nombre: volumen total en kg; peso máximo por semana en kg):',
    ...(ejercicios.length > 0 ? ejercicios : ['  ninguno']),
    `- Ejercicios estancados (mismo peso máximo 3 semanas seguidas): ${d.estancados.join(', ') || 'ninguno'}.`,
    `- Comentarios del deportista: ${comentarios.join(' | ') || 'ninguno'}.`,
    `- Notas de lesiones: ${d.notas_lesiones?.trim() ? recortar(d.notas_lesiones.trim()) : 'ninguna'}.`,
    '',
    'INSTRUCCIONES:',
    '1. Escribe en español de México, hablándole de tú, en máximo 4 oraciones (80 palabras). Sin emojis ni listas.',
    '2. Empieza reconociendo algo concreto que hizo bien, usando los datos.',
    '3. Si hay ejercicios estancados, menciona máximo 2 por su nombre y sugiere, sin obligar, subir un poco el peso o las repeticiones.',
    '4. Si los días completos son menos que los planeados, anímalo a ser constante sin regañarlo.',
    '5. Si hay notas de lesiones o un comentario de dolor, recomienda consultar a un profesional de la salud. No des diagnósticos, tratamientos ni consejos médicos.',
    '6. Usa SOLO los datos de arriba. No inventes ejercicios, pesos ni fechas.',
    '7. Si no hubo ningún entrenamiento en el periodo, dilo con amabilidad y anímalo a retomar; no hables de progreso.',
    '',
    'Responde solo con JSON: {"mensaje": "..."}',
  ].join('\n');
}

/** Largo máximo del mensaje que se guarda (por si la IA no respeta las 80 palabras). */
export const MAX_MENSAJE = 700;

/** Saca el mensaje de la respuesta de Gemini, aunque venga con ``` o texto alrededor. */
export function leerMensaje(texto: string): string {
  const limpio = texto.trim().replace(/^```(?:json)?\s*/i, '').replace(/\s*```$/, '');
  let dato: unknown;
  try {
    dato = JSON.parse(limpio);
  } catch {
    const i = limpio.indexOf('{');
    const f = limpio.lastIndexOf('}');
    try {
      dato = i >= 0 && f > i ? JSON.parse(limpio.slice(i, f + 1)) : null;
    } catch {
      dato = null;
    }
  }
  const mensaje = (dato as { mensaje?: unknown } | null)?.mensaje;
  if (typeof mensaje !== 'string' || mensaje.trim().length === 0) {
    throw new ErrorFeedback(502, MENSAJES.respuestaRara);
  }
  const m = mensaje.trim();
  return m.length > MAX_MENSAJE ? `${m.slice(0, MAX_MENSAJE - 1)}…` : m;
}

/** Traduce el código HTTP de Gemini a un error para el usuario. */
export function errorDeGemini(estado: number): ErrorFeedback {
  if (estado === 429) return new ErrorFeedback(429, MENSAJES.cuota);
  if (estado === 400 || estado === 401 || estado === 403 || estado === 404) {
    return new ErrorFeedback(500, MENSAJES.noConfigurada);
  }
  if (estado === 503) return new ErrorFeedback(503, MENSAJES.ocupada);
  return new ErrorFeedback(502, MENSAJES.respuestaRara);
}
