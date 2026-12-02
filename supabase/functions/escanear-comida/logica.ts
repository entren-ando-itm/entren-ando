// Lógica de escanear-comida (ENT-65 / ENT-109): sin red ni base de datos,
// para probarla con `deno test`. index.ts la conecta con Supabase y Gemini.

/** Lo que manda la app. La foto viaja en base64 y nunca se guarda. */
export interface Entrada {
  imagen_base64: string;
  mime: string;
  /** Lo que escribió el usuario (opcional), por ejemplo "con tortillas de harina". */
  texto?: string | null;
}

/** Lo que regresa la función en 200. */
export interface Resultado {
  descripcion: string;
  calorias: number;
  proteinas_g: number;
  carbohidratos_g: number;
  grasas_g: number;
}

/** Error con el mensaje en español que ve el usuario, su código HTTP y un código opcional. */
export class ErrorEscaneo extends Error {
  constructor(readonly estado: number, mensaje: string, readonly codigo?: string) {
    super(mensaje);
  }
}

export const MENSAJES = {
  sinSesion: 'Inicia sesión para escanear tu comida.',
  entradaInvalida: 'No se pudo leer la foto. Toma otra e intenta de nuevo.',
  muyGrande: 'La foto es muy pesada. Toma otra e intenta de nuevo.',
  limite: 'Ya usaste tus 3 escaneos de hoy. Registra tu comida a mano o pásate a Premium.',
  noEsComida: 'No se ve comida en la foto. Toma otra o regístrala a mano.',
  sinRespuesta: 'La IA no respondió a tiempo. Intenta de nuevo o regístrala a mano.',
  respuestaRara: 'La IA respondió algo que no se pudo leer. Intenta de nuevo o regístrala a mano.',
  cuota: 'Se acabó la cuota gratuita de la IA por ahora. Intenta más tarde o regístrala a mano.',
  noConfigurada: 'La IA no está configurada en el servidor. Avísale al equipo.',
  sinSincronizar: 'Tu cuenta todavía no se sincroniza. Conéctate a internet, espera unos segundos e intenta de nuevo.',
} as const;

export const CODIGO_LIMITE = 'limite_escaneos';
export const CODIGO_NO_ES_COMIDA = 'no_es_comida';
export const CODIGO_SIN_SINCRONIZAR = 'sin_sincronizar';

/** 1 MB de foto en base64 ocupa ~1.37 millones de caracteres; dejamos un poco de margen. */
export const MAX_BASE64 = 1_500_000;
const MIMES = ['image/jpeg', 'image/png', 'image/webp'];

/** Revisa la entrada. Lanza ErrorEscaneo(400) si algo está mal. */
export function validarEntrada(dato: unknown): Entrada {
  const e = dato as Partial<Entrada> | null;
  if (!e || typeof e.imagen_base64 !== 'string' || typeof e.mime !== 'string') {
    throw new ErrorEscaneo(400, MENSAJES.entradaInvalida);
  }
  // Acepta también "data:image/jpeg;base64,...".
  const imagen = e.imagen_base64.replace(/^data:[^;]+;base64,/, '').replace(/\s/g, '');
  if (!MIMES.includes(e.mime) || imagen.length < 100 || !/^[A-Za-z0-9+/]+=*$/.test(imagen)) {
    throw new ErrorEscaneo(400, MENSAJES.entradaInvalida);
  }
  if (imagen.length > MAX_BASE64) throw new ErrorEscaneo(400, MENSAJES.muyGrande);
  const texto = typeof e.texto === 'string' ? e.texto.trim().slice(0, 200) : null;
  return { imagen_base64: imagen, mime: e.mime, texto: texto || null };
}

/** Fecha 'AAAA-MM-DD' de Ciudad de México (UTC-6, sin horario de verano). */
export function fechaCdmx(ahora: Date): string {
  return new Date(ahora.getTime() - 6 * 3_600_000).toISOString().slice(0, 10);
}

/** Inicio del día de hoy en Ciudad de México, en UTC, para filtrar solicitud_ia.fecha_hora. */
export function inicioDeHoyUtc(ahora: Date): string {
  return `${fechaCdmx(ahora)}T06:00:00Z`;
}

/**
 * Escaneos que quedan hoy. [maximo] sale de plan.max_escaneos_dia (null = ilimitado,
 * Premium). Devuelve null si no hay límite.
 */
export function restantes(maximo: number | null, usadosHoy: number): number | null {
  if (maximo === null) return null;
  return Math.max(0, maximo - usadosHoy);
}

/** Esquema de salida para Gemini (responseSchema, subconjunto de OpenAPI). */
export const ESQUEMA_RESPUESTA = {
  type: 'OBJECT',
  properties: {
    es_comida: { type: 'BOOLEAN' },
    descripcion: { type: 'STRING' },
    calorias: { type: 'INTEGER' },
    proteinas_g: { type: 'NUMBER' },
    carbohidratos_g: { type: 'NUMBER' },
    grasas_g: { type: 'NUMBER' },
  },
  required: ['es_comida', 'descripcion', 'calorias', 'proteinas_g', 'carbohidratos_g', 'grasas_g'],
};

/** Instrucción para Gemini. Solo la foto y el texto del usuario; nada personal. */
export function construirPrompt(texto: string | null | undefined): string {
  return [
    'Eres nutriólogo. Mira la foto y estima la comida que se ve en la porción que aparece.',
    'Responde en español de México.',
    '- es_comida: false si en la foto no hay comida ni bebida (y deja los números en 0).',
    '- descripcion: corta, con la cantidad aproximada, por ejemplo "Tacos de pastor (3) con piña".',
    '- calorias en kcal (entero) y proteinas_g, carbohidratos_g y grasas_g en gramos, de TODO lo que se ve.',
    '- Usa porciones típicas de México si no se puede saber el tamaño. Es una estimación, no inventes precisión.',
    texto ? `El usuario aclara: "${texto.replace(/"/g, "'")}". Tómalo en cuenta.` : 'El usuario no agregó texto.',
  ].join('\n');
}

/** Saca el objeto JSON aunque la IA agregue texto o ``` alrededor. */
export function extraerJson(texto: string): unknown {
  const limpio = texto.trim().replace(/^```(?:json)?\s*/i, '').replace(/\s*```$/, '');
  try {
    return JSON.parse(limpio);
  } catch {
    const inicio = limpio.indexOf('{');
    const fin = limpio.lastIndexOf('}');
    if (inicio < 0 || fin <= inicio) throw new ErrorEscaneo(502, MENSAJES.respuestaRara);
    try {
      return JSON.parse(limpio.slice(inicio, fin + 1));
    } catch {
      throw new ErrorEscaneo(502, MENSAJES.respuestaRara);
    }
  }
}

const numero = (v: unknown, max: number) => {
  const n = Number(v);
  return Number.isFinite(n) ? Math.min(max, Math.max(0, n)) : NaN;
};
const unDecimal = (n: number) => Math.round(n * 10) / 10;

/**
 * Convierte la respuesta de la IA en un resultado válido. Lanza 422
 * `no_es_comida` si la IA dice que no hay comida, y 502 si viene mal.
 */
export function normalizarResultado(dato: unknown): Resultado {
  const r = dato as Record<string, unknown> | null;
  if (!r || typeof r !== 'object') throw new ErrorEscaneo(502, MENSAJES.respuestaRara);
  if (r.es_comida === false) throw new ErrorEscaneo(422, MENSAJES.noEsComida, CODIGO_NO_ES_COMIDA);
  const descripcion = typeof r.descripcion === 'string' ? r.descripcion.trim().slice(0, 120) : '';
  const calorias = numero(r.calorias, 5000);
  const proteinas = numero(r.proteinas_g, 500);
  const carbohidratos = numero(r.carbohidratos_g, 1000);
  const grasas = numero(r.grasas_g, 500);
  if (!descripcion || [calorias, proteinas, carbohidratos, grasas].some(Number.isNaN)) {
    throw new ErrorEscaneo(502, MENSAJES.respuestaRara);
  }
  if (calorias === 0) throw new ErrorEscaneo(422, MENSAJES.noEsComida, CODIGO_NO_ES_COMIDA);
  return {
    descripcion,
    calorias: Math.round(calorias),
    proteinas_g: unDecimal(proteinas),
    carbohidratos_g: unDecimal(carbohidratos),
    grasas_g: unDecimal(grasas),
  };
}

/** Traduce la respuesta HTTP de Gemini a un error en español. */
export function errorDeGemini(estado: number): ErrorEscaneo {
  if (estado === 429) return new ErrorEscaneo(429, MENSAJES.cuota);
  if ([400, 401, 403, 404].includes(estado)) return new ErrorEscaneo(500, MENSAJES.noConfigurada);
  return new ErrorEscaneo(504, MENSAJES.sinRespuesta);
}
