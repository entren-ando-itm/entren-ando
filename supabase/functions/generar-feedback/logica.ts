// Lógica de generar-feedback (ENT-68 / ENT-113): sin red ni base de datos,
// para probarla con `deno test`. index.ts la conecta con Supabase y Gemini.
//
// Decisiones del PO (29 de noviembre):
// - El estancamiento lo calcula este código, no Gemini (Gemini solo redacta).
// - En la generación inmediata (demo) se analiza "hasta hoy" según el plan.
// - 1 generación inmediata al día por usuario (3 para el demo), solo con datos nuevos (30/11).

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
  /** Lo mismo del periodo anterior, ya comparado por el código (ENT-68, decisión del PO del 30/11). */
  comparacion?: Comparacion | null;
  /** Días de la rutina que salieron parciales o sin registro 3 o más de las últimas 4 semanas. */
  patrones?: string[];
  comidas?: ResumenComidas | null;
  necesidades?: Necesidades | null;
  peso?: CambioPeso | null;
  objetivo?: string | null;
}

export class ErrorFeedback extends Error {
  constructor(readonly estado: number, mensaje: string) {
    super(mensaje);
  }
}

export const MENSAJES = {
  sinSesion: 'Inicia sesión para generar tu feedback.',
  limiteHoy: 'Ya generaste tu feedback de hoy. Vuelve mañana o espera el de tu plan.',
  cuota: 'Se acabó la cuota gratuita de la IA por ahora. Intenta más tarde.',
  sinRespuesta: 'La IA no respondió a tiempo. Intenta de nuevo.',
  respuestaRara: 'La IA respondió algo que no se pudo leer. Intenta de nuevo.',
  noConfigurada: 'La IA no está configurada en el servidor. Avísale al equipo.',
  ocupada: 'La IA está saturada en este momento. Intenta de nuevo en unos minutos.',
  sinNovedades: 'Todavía no hay entrenamientos, comidas ni mediciones nuevos desde tu último mensaje. ' +
    'Registra algo y vuelve a intentarlo.',
} as const;

/**
 * Generaciones inmediatas por día (decisión del PO del 30/11): 1 para todos, 3 para el
 * usuario demo de la presentación. Solo cuentan las que salieron bien.
 */
export const MAX_INMEDIATOS_DIA = 1;
export const MAX_INMEDIATOS_DEMO = 3;
export const CORREO_DEMO = 'demo@entrenando.test';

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
export const bloquearInmediato = (inmediatosHoy: number, esDemo = false) =>
  inmediatosHoy >= (esDemo ? MAX_INMEDIATOS_DEMO : MAX_INMEDIATOS_DIA);

// ---------------------------------------------------------------- Gemini

/** Esquema de salida para Gemini (responseSchema). */
export const ESQUEMA_RESPUESTA = {
  type: 'OBJECT',
  properties: {
    titular: { type: 'STRING' },
    logros: { type: 'ARRAY', items: { type: 'STRING' } },
    sugerencias: {
      type: 'ARRAY',
      items: {
        type: 'OBJECT',
        properties: {
          tipo: { type: 'STRING', enum: ['entrenamiento', 'comida', 'constancia'] },
          texto: { type: 'STRING' },
        },
        required: ['tipo', 'texto'],
      },
    },
  },
  required: ['titular', 'logros', 'sugerencias'],
};

/**
 * Formato del mensaje guardado (decisión del PO del 30/11): texto plano que la app
 * sabe dibujar, para no cambiar el esquema de feedback_ia.
 *
 *   Titular de una línea
 *   ## Lo que hiciste bien
 *   - logro
 *   ## Para la próxima
 *   - [entrenamiento] sugerencia
 */
export const SECCION_LOGROS = '## Lo que hiciste bien';
export const SECCION_SUGERENCIAS = '## Para la próxima';
const TIPOS_SUGERENCIA = ['entrenamiento', 'comida', 'constancia'];

const limpiarLinea = (t: unknown) =>
  typeof t === 'string' ? t.replace(/\s+/g, ' ').replace(/^[-#\s]+/, '').trim().slice(0, 220) : '';

/** Arma el texto guardado a partir de la respuesta estructurada de Gemini. */
export function armarMensaje(dato: unknown): string {
  const d = dato as { titular?: unknown; logros?: unknown; sugerencias?: unknown; mensaje?: unknown } | null;
  // Respuesta vieja de un solo párrafo: se guarda tal cual.
  if (d && typeof d.mensaje === 'string' && d.titular === undefined) return d.mensaje.trim();
  const titular = limpiarLinea(d?.titular);
  if (!titular) throw new ErrorFeedback(502, MENSAJES.respuestaRara);
  const logros = (Array.isArray(d?.logros) ? d!.logros : []).map(limpiarLinea).filter(Boolean).slice(0, 2);
  const sugerencias = (Array.isArray(d?.sugerencias) ? d!.sugerencias : [])
    .map((x) => {
      const s = x as { tipo?: unknown; texto?: unknown };
      const tipo = TIPOS_SUGERENCIA.includes(String(s?.tipo)) ? String(s.tipo) : 'entrenamiento';
      const texto = limpiarLinea(s?.texto);
      return texto ? `- [${tipo}] ${texto}` : '';
    })
    .filter(Boolean)
    .slice(0, 3);
  const lineas = [titular];
  if (logros.length > 0) lineas.push(SECCION_LOGROS, ...logros.map((l) => `- ${l}`));
  if (sugerencias.length > 0) lineas.push(SECCION_SUGERENCIAS, ...sugerencias);
  return lineas.join('\n');
}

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
    `- Días de entrenamiento por semana en su rutina: ${d.dias_por_semana}.`,
    '- Ejercicios (nombre: peso total levantado en kg; peso máximo por semana en kg):',
    ...(ejercicios.length > 0 ? ejercicios : ['  ninguno']),
    `- Ejercicios estancados (mismo peso máximo 3 semanas seguidas): ${d.estancados.join(', ') || 'ninguno'}.`,
    `- Comentarios del deportista: ${comentarios.join(' | ') || 'ninguno'}.`,
    ...lineasExtra(d),
    `- Notas de lesiones: ${d.notas_lesiones?.trim() ? recortar(d.notas_lesiones.trim()) : 'ninguna'}.`,
    '',
    'INSTRUCCIONES (habla como su entrenador, en español de México, de tú, cálido y directo; sin emojis, sin "Hola", sin "notamos" ni "te invitamos"):',
    '1. titular: UNA oración de máximo 20 palabras con lo más importante del periodo y un número real (por ejemplo, la comparación con el periodo anterior).',
    '2. logros: 1 o 2 frases cortas (máximo 20 palabras cada una) con algo concreto que hizo bien. Si no hubo entrenamientos, una frase amable para retomar.',
    '3. sugerencias: de 1 a 3, cada una de máximo 25 palabras, accionable para el siguiente periodo, con su tipo (entrenamiento, comida o constancia).',
    '4. Si hay ejercicios estancados, una sugerencia de entrenamiento para subir un poco el peso o las repeticiones de máximo 2 de ellos, por su nombre.',
    '5. Nunca digas "volumen": di "peso total levantado" o "levantaste X kg en total" (es la suma de peso por repeticiones de todas sus series). Dilo junto con la diferencia contra el periodo anterior, por ejemplo "levantaste 2,226 kg en total, 350 kg más que la semana anterior (1,876 kg)". Si es 0 kg (ejercicios sin peso) no lo menciones; habla de días o repeticiones.',
    '6. Solo habla de un patrón de días si aparece en "Patrones". Un caso aislado no es un patrón.',
    '7. Comida y peso: máximo 1 sugerencia de comida, práctica y concreta (por ejemplo, un alimento para sumar proteína), comparando con lo estimado para su objetivo. Nunca des dietas, cantidades estrictas ni consejos médicos. Si registró comida menos de 3 días, la sugerencia de comida es registrar sus comidas.',
    '8. Si hay notas de lesiones o un comentario de dolor, una sugerencia de consultar a un profesional de la salud. Sin diagnósticos ni tratamientos.',
    '9. Cuando hables de un cambio contra el periodo anterior, di cuánto cambió y el número de antes. Escribe los miles con coma (2,226).',
    '10. Solo di que un ejercicio subió de peso si aparece en "Subió de peso máximo en", con su antes y ahora. Si un ejercicio no estaba en el periodo anterior, no digas que subió.',
    '11. Usa SOLO los datos de arriba. No inventes ejercicios, pesos, fechas ni causas.',
    '',
    'Responde solo con JSON: {"titular": "...", "logros": ["..."], "sugerencias": [{"tipo": "entrenamiento", "texto": "..."}]}',
  ].join('\n');
}

/** Largo máximo del mensaje que se guarda (por si la IA no respeta las 80 palabras). */
export const MAX_MENSAJE = 1200;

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
  if (!dato || typeof dato !== 'object') throw new ErrorFeedback(502, MENSAJES.respuestaRara);
  const m = armarMensaje(dato);
  if (!m) throw new ErrorFeedback(502, MENSAJES.respuestaRara);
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

// ---------------------------------------------------------------- comparación, comida y peso
// Decisión del PO (30/11): el código calcula todo esto; Gemini solo lo usa para redactar.

/** El periodo anterior del mismo largo (termina el día antes de que empieza [p]). */
export function periodoAnterior(p: Periodo): Periodo {
  const largo = diasEntre(p.inicio, p.fin);
  const fin = sumarDias(p.inicio, -1);
  return { tipo: p.tipo, inicio: sumarDias(fin, -(largo - 1)), fin };
}

export interface Comparacion {
  completos: [number, number]; // [anterior, actual]
  parciales: [number, number];
  volumen_kg: [number, number];
  /** Ejercicios cuyo peso máximo subió contra el periodo anterior. */
  subieron: { nombre: string; antes: number; ahora: number }[];
}

const volumenTotal = (series: SerieDato[]) =>
  redondear(series.reduce((t, s) => t + (s.peso_kg >= 0 && s.repeticiones >= 0 ? s.peso_kg * s.repeticiones : 0), 0));

const maximos = (series: SerieDato[]) => {
  const m = new Map<number, { nombre: string; kg: number }>();
  for (const s of series) {
    const previo = m.get(s.id_ejercicio);
    if (!previo || s.peso_kg > previo.kg) m.set(s.id_ejercicio, { nombre: s.nombre_oficial, kg: s.peso_kg });
  }
  return m;
};

/** Compara días y series del periodo con los del anterior. */
export function compararPeriodos(
  diasActual: ConteoDias,
  diasAnterior: ConteoDias,
  seriesActual: SerieDato[],
  seriesAnterior: SerieDato[],
): Comparacion {
  const ahora = maximos(seriesActual);
  const antes = maximos(seriesAnterior);
  const subieron = [...ahora.entries()]
    .filter(([id, e]) => e.kg > 0 && (antes.get(id)?.kg ?? Infinity) < e.kg)
    .map(([id, e]) => ({ nombre: e.nombre, antes: redondear(antes.get(id)!.kg), ahora: redondear(e.kg) }))
    .sort((a, b) => (b.ahora - b.antes) - (a.ahora - a.antes))
    .slice(0, 3);
  return {
    completos: [diasAnterior.verde, diasActual.verde],
    parciales: [diasAnterior.naranja, diasActual.naranja],
    volumen_kg: [volumenTotal(seriesAnterior), volumenTotal(seriesActual)],
    subieron,
  };
}

const NOMBRES_DIA = ['', 'lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];

/**
 * Patrones con evidencia: un día de la rutina que salió parcial o sin registro en 3 o más
 * de las últimas 4 semanas que terminan en [fin]. Una o dos veces puede ser una mala racha,
 * así que no cuenta (decisión del PO del 30/11).
 */
export function detectarPatrones(
  sesiones: SesionDato[],
  diasEntreno: number[] | undefined,
  fin: string,
  desde?: string,
): string[] {
  if (!diasEntreno || diasEntreno.length === 0) return [];
  const estado = new Map<string, EstadoSesion>();
  for (const s of sesiones) {
    const previo = estado.get(s.fecha);
    if (!previo || PRIORIDAD[s.estado] > PRIORIDAD[previo]) estado.set(s.fecha, s.estado);
  }
  const patrones: string[] = [];
  for (const dia of diasEntreno) {
    let malas = 0;
    let semanas = 0;
    for (let i = 0; i < 28; i++) {
      const fecha = sumarDias(fin, -i);
      if (diaSemanaDe(fecha) !== dia) continue;
      // Solo desde que empezó a usar la app (inicio del ciclo y primera sesión): las semanas
      // de antes no son "sin registro", es que todavía no la usaba.
      if (desde && fecha < desde) continue;
      semanas++;
      if (estado.get(fecha) !== 'completa') malas++;
    }
    if (semanas >= 3 && malas >= 3) {
      patrones.push(`El ${NOMBRES_DIA[dia]} quedó parcial o sin registro ${malas} de las últimas ${semanas} semanas`);
    }
  }
  return patrones;
}

export interface ComidaDato {
  fecha: string;
  calorias: number;
  proteinas_g: number;
  carbohidratos_g: number;
  grasas_g: number;
}

export interface ResumenComidas {
  dias_con_registro: number;
  /** Promedios por día con registro. */
  calorias: number;
  proteinas_g: number;
  carbohidratos_g: number;
  grasas_g: number;
}

/** Promedio diario de lo que registró (solo los días que registró algo). */
export function resumirComidas(comidas: ComidaDato[]): ResumenComidas | null {
  const porDia = new Map<string, ComidaDato>();
  for (const c of comidas) {
    const d = porDia.get(c.fecha) ?? { fecha: c.fecha, calorias: 0, proteinas_g: 0, carbohidratos_g: 0, grasas_g: 0 };
    d.calorias += c.calorias || 0;
    d.proteinas_g += c.proteinas_g || 0;
    d.carbohidratos_g += c.carbohidratos_g || 0;
    d.grasas_g += c.grasas_g || 0;
    porDia.set(c.fecha, d);
  }
  const n = porDia.size;
  if (n === 0) return null;
  const suma = (k: keyof Omit<ComidaDato, 'fecha'>) => [...porDia.values()].reduce((t, d) => t + d[k], 0);
  return {
    dias_con_registro: n,
    calorias: Math.round(suma('calorias') / n),
    proteinas_g: Math.round(suma('proteinas_g') / n),
    carbohidratos_g: Math.round(suma('carbohidratos_g') / n),
    grasas_g: Math.round(suma('grasas_g') / n),
  };
}

export interface Necesidades {
  calorias: number;
  proteina_min_g: number;
  proteina_max_g: number;
}

/**
 * Estimación aproximada para dar contexto a los tips (no es una dieta): Mifflin-St Jeor
 * con un factor de actividad por días de entrenamiento, ajustada por objetivo, y proteína
 * de 1.6 a 2.2 g por kg. Sin peso o estatura no se estima.
 */
export function estimarNecesidades(d: {
  peso_kg?: number | null;
  estatura_cm?: number | null;
  edad?: number | null;
  sexo?: string | null;
  dias_por_semana: number;
  objetivo?: string | null;
}): Necesidades | null {
  if (!d.peso_kg || !d.estatura_cm) return null;
  const edad = d.edad && d.edad > 0 ? d.edad : 25;
  const ajusteSexo = d.sexo === 'masculino' ? 5 : d.sexo === 'femenino' ? -161 : -78;
  const basal = 10 * d.peso_kg + 6.25 * d.estatura_cm - 5 * edad + ajusteSexo;
  const actividad = d.dias_por_semana <= 2 ? 1.375 : d.dias_por_semana <= 4 ? 1.55 : 1.725;
  const objetivo = d.objetivo === 'perdida_grasa' ? 0.85 : d.objetivo === 'hipertrofia' ? 1.1 : 1;
  return {
    calorias: Math.round((basal * actividad * objetivo) / 10) * 10,
    proteina_min_g: Math.round(d.peso_kg * 1.6),
    proteina_max_g: Math.round(d.peso_kg * 2.2),
  };
}

export interface CambioPeso {
  antes: number;
  ahora: number;
  desde: string;
}

/** Primera y última medición (en orden de fecha) desde [desde]; null si hay menos de 2. */
export function cambioDePeso(mediciones: { fecha: string; peso_kg: number }[], desde: string): CambioPeso | null {
  const lista = mediciones.filter((m) => m.fecha >= desde && m.peso_kg > 0).sort((a, b) => a.fecha.localeCompare(b.fecha));
  if (lista.length < 2) return null;
  return { antes: redondear(lista[0].peso_kg), ahora: redondear(lista[lista.length - 1].peso_kg), desde: lista[0].fecha };
}

/** Edad en años cumplidos a [hoy] desde 'AAAA-MM-DD'. */
export function edadEn(fechaNacimiento: string | null | undefined, hoy: string): number | null {
  if (!fechaNacimiento) return null;
  const [a, m, d] = fechaNacimiento.slice(0, 10).split('-').map(Number);
  const [ha, hm, hd] = hoy.split('-').map(Number);
  return ha - a - (hm < m || (hm === m && hd < d) ? 1 : 0);
}

/** Líneas del prompt con la comparación, patrones, comida y peso (vacío si no hay datos). */
export function lineasExtra(d: DatosFeedback): string[] {
  const l: string[] = [];
  const c = d.comparacion;
  if (c) {
    const volumen = c.volumen_kg[0] > 0 || c.volumen_kg[1] > 0
      ? `; peso total levantado ${c.volumen_kg[0]} → ${c.volumen_kg[1]} kg (${c.volumen_kg[1] - c.volumen_kg[0] >= 0 ? '+' : ''}${redondear(c.volumen_kg[1] - c.volumen_kg[0])} kg)`
      : ''; // 0 kg = ejercicios sin peso: no se menciona (decisión del PO del 30/11)
    l.push(
      `- Comparado con el periodo anterior: días completos ${c.completos[0]} → ${c.completos[1]}; ` +
        `parciales ${c.parciales[0]} → ${c.parciales[1]}${volumen}.`,
    );
    if (c.subieron.length > 0) {
      l.push(`- Subió de peso máximo en: ${c.subieron.map((s) => `${s.nombre} (${s.antes} → ${s.ahora} kg)`).join(', ')}.`);
    }
  }
  l.push(`- Patrones (3 o más semanas): ${d.patrones && d.patrones.length > 0 ? d.patrones.join('; ') : 'ninguno'}.`);
  if (d.objetivo) l.push(`- Objetivo: ${d.objetivo}.`);
  if (d.peso) l.push(`- Peso corporal: ${d.peso.antes} kg (${d.peso.desde}) → ${d.peso.ahora} kg.`);
  const comidas = d.comidas;
  if (comidas) {
    l.push(
      `- Comida registrada ${comidas.dias_con_registro} días; promedio por día: ${comidas.calorias} kcal, ` +
        `${comidas.proteinas_g} g de proteína, ${comidas.carbohidratos_g} g de carbohidratos, ${comidas.grasas_g} g de grasa.`,
    );
  } else {
    l.push('- Comida: no registró comidas en el periodo.');
  }
  if (d.necesidades) {
    l.push(
      `- Estimado aproximado para su objetivo: ${d.necesidades.calorias} kcal al día y de ` +
        `${d.necesidades.proteina_min_g} a ${d.necesidades.proteina_max_g} g de proteína.`,
    );
  }
  return l;
}
