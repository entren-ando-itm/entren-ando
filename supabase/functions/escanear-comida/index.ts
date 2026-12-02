// Edge Function escanear-comida (ENT-65 / ENT-109).
//
// Recibe una foto de comida (base64, menos de 1 MB) y un texto opcional,
// revisa la cuota diaria del plan (RN-02: plan.max_escaneos_dia, NULL =
// ilimitado), pide a Gemini descripción, calorías y macros en JSON y registra
// la llamada en solicitud_ia. La foto no se guarda en ningún lado.
//
// La llave de Gemini es un secreto de Supabase: solo se lee con Deno.env.get
// (decisión 5 de la bitácora). Nunca va en la app ni en este código.
import { createClient } from 'npm:@supabase/supabase-js@2';
import {
  CODIGO_LIMITE,
  CODIGO_SIN_SINCRONIZAR,
  construirPrompt,
  ErrorEscaneo,
  errorDeGemini,
  ESQUEMA_RESPUESTA,
  extraerJson,
  inicioDeHoyUtc,
  MENSAJES,
  normalizarResultado,
  restantes,
  validarEntrada,
} from './logica.ts';

/** Modelo de Gemini. Se cambia con el secreto GEMINI_MODELO sin tocar código. */
const MODELO = Deno.env.get('GEMINI_MODELO') ?? 'gemini-3.5-flash-lite';
const URL_GEMINI = Deno.env.get('GEMINI_URL_BASE') ?? 'https://generativelanguage.googleapis.com';

/** La app espera 25 s; la ERS pide menos de 20 s (ENT-65, criterio 1). */
const ESPERA_GEMINI_MS = 20_000;

const CABECERAS = {
  'Content-Type': 'application/json; charset=utf-8',
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

const responder = (estado: number, cuerpo: unknown) =>
  new Response(JSON.stringify(cuerpo), { status: estado, headers: CABECERAS });

/** Manda la foto a Gemini y devuelve el texto JSON. */
async function llamarGemini(imagen: string, mime: string, prompt: string): Promise<string> {
  const llave = Deno.env.get('GEMINI_API_KEY');
  if (!llave) throw new ErrorEscaneo(500, MENSAJES.noConfigurada);
  let respuesta: Response;
  try {
    respuesta = await fetch(`${URL_GEMINI}/v1beta/models/${MODELO}:generateContent`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'x-goog-api-key': llave },
      body: JSON.stringify({
        contents: [{
          role: 'user',
          parts: [{ inline_data: { mime_type: mime, data: imagen } }, { text: prompt }],
        }],
        generationConfig: {
          responseMimeType: 'application/json',
          responseSchema: ESQUEMA_RESPUESTA,
          temperature: 0.2,
          // Pensar poco: así responde en pocos segundos.
          thinkingConfig: { thinkingLevel: 'low' },
        },
      }),
      signal: AbortSignal.timeout(ESPERA_GEMINI_MS),
    });
  } catch (e) {
    console.error('escanear-comida: Gemini no respondió a tiempo', MODELO, String(e));
    throw new ErrorEscaneo(504, MENSAJES.sinRespuesta);
  }
  if (!respuesta.ok) {
    console.error('escanear-comida: Gemini respondió', respuesta.status, (await respuesta.text().catch(() => '')).slice(0, 500));
    throw errorDeGemini(respuesta.status);
  }
  const datos = await respuesta.json().catch(() => null);
  const texto = datos?.candidates?.[0]?.content?.parts?.[0]?.text;
  if (typeof texto !== 'string') {
    console.error('escanear-comida: respuesta sin texto', JSON.stringify(datos)?.slice(0, 500));
    throw new ErrorEscaneo(502, MENSAJES.respuestaRara);
  }
  return texto;
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CABECERAS });
  if (req.method !== 'POST') return responder(405, { error: 'Usa POST.' });

  const url = Deno.env.get('SUPABASE_URL')!;
  const llaveAnonima = Deno.env.get('SUPABASE_ANON_KEY')!;
  const llaveServicio = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;

  // 1. Validar el JWT del usuario (no se confía en un id que mande la app).
  const autorizacion = req.headers.get('Authorization') ?? '';
  const comoUsuario = createClient(url, llaveAnonima, { global: { headers: { Authorization: autorizacion } } });
  const { data: sesion } = await comoUsuario.auth.getUser();
  const usuario = sesion?.user;
  if (!usuario) return responder(401, { error: MENSAJES.sinSesion });

  // 2. Validar la foto.
  let entrada;
  try {
    entrada = validarEntrada(await req.json());
  } catch (e) {
    const err = e instanceof ErrorEscaneo ? e : new ErrorEscaneo(400, MENSAJES.entradaInvalida);
    return responder(err.estado, { error: err.message });
  }

  // solicitud_ia solo la escribe el servidor (RLS, decisión 7): cliente de servicio.
  const servidor = createClient(url, llaveServicio, { auth: { persistSession: false } });

  // 3. Cuota del día (RN-02). Solo cuentan los escaneos completados desde la
  // medianoche de Ciudad de México. Se revisa ANTES de llamar a Gemini.
  let maximo: number | null;
  let usadosHoy = 0;
  try {
    const { data: filaUsuario, error: errorUsuario } = await servidor
      .from('usuario').select('id_plan').eq('id_usuario', usuario.id).maybeSingle();
    if (errorUsuario) throw errorUsuario;
    if (!filaUsuario) return responder(409, { error: MENSAJES.sinSincronizar, codigo: CODIGO_SIN_SINCRONIZAR });
    const { data: filaPlan, error: errorPlan } = await servidor
      .from('plan').select('max_escaneos_dia').eq('id_plan', filaUsuario.id_plan).maybeSingle();
    if (errorPlan || !filaPlan) throw errorPlan ?? new Error('plan no encontrado');
    maximo = filaPlan.max_escaneos_dia as number | null;
    if (maximo !== null) {
      const { count, error } = await servidor.from('solicitud_ia')
        .select('id_solicitud', { count: 'exact', head: true })
        .eq('id_usuario', usuario.id).eq('tipo', 'escaneo').eq('estado', 'completada')
        .gte('fecha_hora', inicioDeHoyUtc(new Date()));
      if (error) throw error;
      usadosHoy = count ?? 0;
      if (usadosHoy >= maximo) {
        return responder(429, { error: MENSAJES.limite, codigo: CODIGO_LIMITE, restantes: 0 });
      }
    }
  } catch (e) {
    console.error('escanear-comida: no se pudo revisar la cuota', e instanceof Error ? e.message : e);
    return responder(500, { error: 'No se pudo revisar tu plan. Intenta de nuevo.' });
  }

  const idSolicitud = crypto.randomUUID();
  const { error: errorAlta } = await servidor.from('solicitud_ia').insert({
    id_solicitud: idSolicitud,
    id_usuario: usuario.id,
    tipo: 'escaneo',
    estado: 'pendiente',
  });
  if (errorAlta) {
    console.error('escanear-comida: no se pudo crear solicitud_ia', errorAlta.message);
    return responder(500, { error: 'No se pudo registrar la solicitud. Intenta de nuevo.' });
  }
  const terminar = (estado: 'completada' | 'fallida') =>
    servidor.from('solicitud_ia')
      .update({ estado, actualizado_en: new Date().toISOString() })
      .eq('id_solicitud', idSolicitud);

  // 4. Gemini. Si falla o no es comida, la solicitud queda fallida y no cuenta.
  try {
    const texto = await llamarGemini(entrada.imagen_base64, entrada.mime, construirPrompt(entrada.texto));
    const resultado = normalizarResultado(extraerJson(texto));
    await terminar('completada');
    return responder(200, {
      id_solicitud: idSolicitud,
      ...resultado,
      restantes: restantes(maximo, usadosHoy + 1),
    });
  } catch (e) {
    await terminar('fallida');
    if (e instanceof ErrorEscaneo) {
      return responder(e.estado, { error: e.message, codigo: e.codigo, id_solicitud: idSolicitud });
    }
    console.error('escanear-comida: error inesperado', e);
    return responder(500, { error: 'Algo falló al escanear tu comida. Intenta de nuevo.' });
  }
});
