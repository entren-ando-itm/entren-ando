// Edge Function generar-feedback (ENT-68: ENT-113, ENT-114 y ENT-115).
//
// Dos modos:
// 1. Usuario (demo, ENT-115): la app llama con el JWT y {"ahora": true}. Genera
//    el feedback "hasta hoy" según su plan. 1 al día, 3 para el demo (MAX_INMEDIATOS_DIA).
// 2. Programado (ENT-114): pg_cron llama con la cabecera x-cron-secreto y
//    {"tipo": "semanal" | "mensual"}. Recorre a los usuarios cuyo plan tiene esa
//    frecuencia y genera el feedback del periodo anterior cerrado.
//
// Las cuentas (días por color, volumen, estancamiento) las hace logica.ts; Gemini
// solo redacta el mensaje. Si no hubo entrenamientos se guarda un mensaje fijo y
// no se llama a Gemini. La llave de Gemini es un secreto de Supabase.
//
// Se publica con --no-verify-jwt: pg_cron no manda un JWT, solo x-cron-secreto.
// El modo usuario revisa el JWT aquí mismo con auth.getUser().
import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2';
import {
  bloquearInmediato,
  calcularPeriodo,
  cambioDePeso,
  type ComidaDato,
  compararPeriodos,
  contarDias,
  CORREO_DEMO,
  detectarPatrones,
  edadEn,
  estimarNecesidades,
  periodoAnterior,
  resumirComidas,
  type DatosFeedback,
  detectarEstancamiento,
  ErrorFeedback,
  errorDeGemini,
  ESQUEMA_RESPUESTA,
  fechaCdmx,
  leerMensaje,
  lunesDe,
  MENSAJE_SIN_ENTRENOS,
  MENSAJES,
  type Periodo,
  resumirEjercicios,
  type SerieDato,
  type SesionDato,
  sinEntrenos,
  construirPrompt,
  sumarDias,
  type TipoPeriodo,
} from './logica.ts';

const MODELO = Deno.env.get('GEMINI_MODELO') ?? 'gemini-3.5-flash-lite';
const URL_GEMINI = Deno.env.get('GEMINI_URL_BASE') ?? 'https://generativelanguage.googleapis.com';
/** La app espera 40 s; el modelo Flash nuevo piensa antes de responder. */
const ESPERA_GEMINI_MS = 35_000;

const CABECERAS = {
  'Content-Type': 'application/json; charset=utf-8',
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-cron-secreto',
};
const responder = (estado: number, cuerpo: unknown) =>
  new Response(JSON.stringify(cuerpo), { status: estado, headers: CABECERAS });

/** Llama a Gemini pidiendo {"mensaje": "..."}. Devuelve el mensaje ya limpio. */
async function redactarConGemini(prompt: string): Promise<string> {
  const llave = Deno.env.get('GEMINI_API_KEY');
  if (!llave) throw new ErrorFeedback(500, MENSAJES.noConfigurada);
  let respuesta: Response;
  try {
    respuesta = await fetch(`${URL_GEMINI}/v1beta/models/${MODELO}:generateContent`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'x-goog-api-key': llave },
      body: JSON.stringify({
        contents: [{ role: 'user', parts: [{ text: prompt }] }],
        generationConfig: {
          responseMimeType: 'application/json',
          responseSchema: ESQUEMA_RESPUESTA,
          temperature: 0.6,
          // Un resumen corto no necesita razonar mucho: menos espera y menos cuota.
          thinkingConfig: { thinkingLevel: 'low' },
        },
      }),
      signal: AbortSignal.timeout(ESPERA_GEMINI_MS),
    });
  } catch {
    throw new ErrorFeedback(504, MENSAJES.sinRespuesta);
  }
  if (!respuesta.ok) {
    // Se registra en los logs de la función para saber qué contestó Gemini.
    const detalle = await respuesta.text().catch(() => '');
    console.error('generar-feedback: Gemini respondió', respuesta.status, detalle.slice(0, 500));
    throw errorDeGemini(respuesta.status);
  }
  const datos = await respuesta.json().catch(() => null);
  const texto = datos?.candidates?.[0]?.content?.parts?.[0]?.text;
  if (typeof texto !== 'string') {
    console.error('generar-feedback: Gemini sin texto', JSON.stringify(datos)?.slice(0, 500));
    throw new ErrorFeedback(502, MENSAJES.respuestaRara);
  }
  try {
    return leerMensaje(texto);
  } catch (e) {
    console.error('generar-feedback: no se pudo leer el mensaje', texto.slice(0, 500));
    throw e;
  }
}

/** Junta de la base lo que necesita logica.ts para un usuario y un periodo. */
async function juntarDatos(db: SupabaseClient, idUsuario: string, periodo: Periodo): Promise<DatosFeedback> {
  const anterior = periodoAnterior(periodo);
  const { data: perfil } = await db.from('perfil_entrenamiento')
    .select('dias_por_semana, notas_lesiones, objetivo')
    .eq('id_usuario', idUsuario).eq('eliminado', false).maybeSingle();

  const { data: sesiones, error: errorSesiones } = await db.from('sesion_entrenamiento')
    .select('fecha, estado, comentario')
    .eq('id_usuario', idUsuario).eq('eliminado', false)
    // Desde el periodo anterior (para comparar) y al menos 4 semanas (para los patrones).
    .gte('fecha', [anterior.inicio, sumarDias(periodo.fin, -27)].sort()[0]).lte('fecha', periodo.fin);
  if (errorSesiones) throw errorSesiones;

  // Para el estancamiento hacen falta 3 semanas, aunque el periodo sea de una.
  const desdeEstancamiento = sumarDias(lunesDe(periodo.fin), -14);
  const desde = [desdeEstancamiento, anterior.inicio].sort()[0];
  const { data: filas, error: errorSeries } = await db.from('serie')
    .select('peso_kg, repeticiones, registro_ejercicio!inner(id_ejercicio, eliminado, ' +
      'ejercicio(nombre_oficial), sesion_entrenamiento!inner(fecha, id_usuario, eliminado))')
    .eq('eliminado', false)
    .not('completada_en', 'is', null) // solo series hechas
    .eq('registro_ejercicio.eliminado', false)
    .eq('registro_ejercicio.sesion_entrenamiento.id_usuario', idUsuario)
    .eq('registro_ejercicio.sesion_entrenamiento.eliminado', false)
    .gte('registro_ejercicio.sesion_entrenamiento.fecha', desde)
    .lte('registro_ejercicio.sesion_entrenamiento.fecha', periodo.fin);
  if (errorSeries) throw errorSeries;

  // deno-lint-ignore no-explicit-any
  const series: SerieDato[] = (filas ?? []).map((f: any) => ({
    fecha: f.registro_ejercicio.sesion_entrenamiento.fecha,
    id_ejercicio: f.registro_ejercicio.id_ejercicio,
    nombre_oficial: f.registro_ejercicio.ejercicio?.nombre_oficial ?? `Ejercicio ${f.registro_ejercicio.id_ejercicio}`,
    peso_kg: Number(f.peso_kg),
    repeticiones: Number(f.repeticiones),
  }));
  // Alias del usuario: el mensaje nombra los ejercicios como él los ve en la app.
  const { data: alias } = await db.from('usuario_ejercicio')
    .select('id_ejercicio, nombre_alias').eq('id_usuario', idUsuario).eq('eliminado', false);
  const nombres = new Map<number, string>();
  for (const a of (alias ?? []) as { id_ejercicio: number; nombre_alias: string | null }[]) {
    if (a.nombre_alias?.trim()) nombres.set(a.id_ejercicio, a.nombre_alias.trim());
  }
  for (const s of series) s.nombre_oficial = nombres.get(s.id_ejercicio) ?? s.nombre_oficial;

  // Días con entrenamiento del ciclo activo, para no contar los descansos como grises.
  const { data: ciclo } = await db.from('ciclo_rutina').select('id_ciclo, fecha_inicio')
    .eq('id_usuario', idUsuario).eq('estado', 'activo').eq('eliminado', false).limit(1).maybeSingle();
  let diasEntreno: number[] | undefined;
  if (ciclo) {
    const { data: dias } = await db.from('dia_rutina').select('dia_semana')
      .eq('id_ciclo', ciclo.id_ciclo).eq('es_descanso', false).eq('eliminado', false);
    diasEntreno = ((dias ?? []) as { dia_semana: number }[]).map((d) => d.dia_semana);
  }

  const delPeriodo = series.filter((s) => s.fecha >= periodo.inicio);
  const delAnterior = series.filter((s) => s.fecha >= anterior.inicio && s.fecha <= anterior.fin);
  const todasSesiones = (sesiones ?? []) as SesionDato[];
  const listaSesiones = todasSesiones.filter((s) => s.fecha >= periodo.inicio);
  const dias = contarDias(periodo, listaSesiones, diasEntreno);
  const diasAnterior = contarDias(anterior, todasSesiones, diasEntreno);

  // Comida del periodo (fecha_hora en UTC → día de Ciudad de México).
  const { data: filasComida } = await db.from('registro_comida')
    .select('fecha_hora, calorias, proteinas_g, carbohidratos_g, grasas_g')
    .eq('id_usuario', idUsuario).eq('eliminado', false)
    .gte('fecha_hora', `${periodo.inicio}T06:00:00Z`).lt('fecha_hora', `${sumarDias(periodo.fin, 1)}T06:00:00Z`);
  // deno-lint-ignore no-explicit-any
  const comidas: ComidaDato[] = (filasComida ?? []).map((c: any) => ({
    fecha: fechaCdmx(new Date(c.fecha_hora)),
    calorias: Number(c.calorias ?? 0),
    proteinas_g: Number(c.proteinas_g ?? 0),
    carbohidratos_g: Number(c.carbohidratos_g ?? 0),
    grasas_g: Number(c.grasas_g ?? 0),
  }));

  // Peso: mediciones desde el periodo anterior; la más reciente sirve para estimar.
  const { data: filasMedicion } = await db.from('medicion_biometrica')
    .select('fecha, peso_kg, estatura_cm').eq('id_usuario', idUsuario).eq('eliminado', false)
    .order('fecha', { ascending: false }).limit(60);
  const mediciones = ((filasMedicion ?? []) as { fecha: string; peso_kg: number; estatura_cm: number }[])
    .map((m) => ({ fecha: m.fecha, peso_kg: Number(m.peso_kg), estatura_cm: Number(m.estatura_cm) }));
  const ultima = mediciones[0];
  const { data: filaUsuario } = await db.from('usuario').select('sexo, fecha_nacimiento')
    .eq('id_usuario', idUsuario).maybeSingle();
  // Los días que de verdad tiene su rutina; el perfil solo si no hay ciclo activo
  // (el perfil puede decir 5 y la rutina tener 3).
  const diasPorSemana = diasEntreno && diasEntreno.length > 0 ? diasEntreno.length : (perfil?.dias_por_semana ?? 3);

  return {
    periodo,
    dias_por_semana: diasPorSemana,
    dias,
    ejercicios: resumirEjercicios(delPeriodo),
    estancados: detectarEstancamiento(series, periodo.fin),
    comentarios: listaSesiones.map((s) => s.comentario ?? '').filter((c) => c.trim().length > 0),
    notas_lesiones: perfil?.notas_lesiones ?? null,
    comparacion: compararPeriodos(dias, diasAnterior, delPeriodo, delAnterior),
    patrones: detectarPatrones(todasSesiones, diasEntreno, periodo.fin, await inicioDeUso(db, idUsuario, ciclo?.fecha_inicio)),
    comidas: resumirComidas(comidas),
    necesidades: estimarNecesidades({
      peso_kg: ultima?.peso_kg,
      estatura_cm: ultima?.estatura_cm,
      edad: edadEn(filaUsuario?.fecha_nacimiento, fechaCdmx(new Date())),
      sexo: filaUsuario?.sexo,
      dias_por_semana: diasPorSemana,
      objetivo: perfil?.objetivo,
    }),
    peso: cambioDePeso(mediciones, anterior.inicio),
    objetivo: perfil?.objetivo ?? null,
  };
}

/** Desde cuándo usa la app: lo más reciente entre el inicio del ciclo y su primera sesión. */
async function inicioDeUso(db: SupabaseClient, idUsuario: string, inicioCiclo?: string | null): Promise<string | undefined> {
  const { data: primera } = await db.from('sesion_entrenamiento').select('fecha')
    .eq('id_usuario', idUsuario).eq('eliminado', false).order('fecha', { ascending: true }).limit(1).maybeSingle();
  const fechas = [inicioCiclo, primera?.fecha].filter((f): f is string => !!f).sort();
  return fechas.length > 0 ? fechas[fechas.length - 1] : undefined;
}

/** Genera y guarda el feedback de un usuario. Devuelve la fila guardada. */
async function generarParaUsuario(db: SupabaseClient, idUsuario: string, periodo: Periodo) {
  const datos = await juntarDatos(db, idUsuario, periodo);
  let mensaje: string;
  let idSolicitud: string | null = null;

  if (sinEntrenos(datos)) {
    mensaje = MENSAJE_SIN_ENTRENOS[periodo.tipo]; // sin Gemini: no gasta cuota ni inventa
  } else {
    idSolicitud = crypto.randomUUID();
    const { error } = await db.from('solicitud_ia')
      .insert({ id_solicitud: idSolicitud, id_usuario: idUsuario, tipo: 'feedback', estado: 'pendiente' });
    if (error) throw error;
    try {
      mensaje = await redactarConGemini(construirPrompt(datos));
    } catch (e) {
      await db.from('solicitud_ia').update({ estado: 'fallida', actualizado_en: new Date().toISOString() })
        .eq('id_solicitud', idSolicitud);
      throw e;
    }
    await db.from('solicitud_ia').update({ estado: 'completada', actualizado_en: new Date().toISOString() })
      .eq('id_solicitud', idSolicitud);
  }

  const fila = {
    id_feedback: crypto.randomUUID(),
    id_usuario: idUsuario,
    tipo_periodo: periodo.tipo,
    periodo_inicio: periodo.inicio,
    periodo_fin: periodo.fin,
    mensaje,
    detecto_estancamiento: datos.estancados.length > 0, // lo decide el código, no Gemini
    leido: false,
    actualizado_en: new Date().toISOString(), // así la sincronización lo baja al celular
  };
  const { error } = await db.from('feedback_ia').insert(fila);
  if (error) throw error;
  return { ...fila, estancados: datos.estancados, uso_gemini: !sinEntrenos(datos) };
}

/** true si hay sesiones, comidas o mediciones creadas o cambiadas después de [desde]. */
async function hayNovedades(db: SupabaseClient, idUsuario: string, desde: string): Promise<boolean> {
  for (const tabla of ['sesion_entrenamiento', 'registro_comida', 'medicion_biometrica']) {
    const { count } = await db.from(tabla).select('*', { count: 'exact', head: true })
      .eq('id_usuario', idUsuario).gt('actualizado_en', desde);
    if ((count ?? 0) > 0) return true;
  }
  // Una serie nueva cambia la sesión del día; por si acaso se revisan también las series.
  const { count } = await db.from('serie').select('id_serie, registro_ejercicio!inner(sesion_entrenamiento!inner(id_usuario))', { count: 'exact', head: true })
    .eq('registro_ejercicio.sesion_entrenamiento.id_usuario', idUsuario).gt('actualizado_en', desde);
  return (count ?? 0) > 0;
}

/** Modo programado: todos los usuarios con esa frecuencia, sin repetir periodos. */
async function generarProgramado(db: SupabaseClient, tipo: TipoPeriodo) {
  const periodo = calcularPeriodo(tipo, fechaCdmx(new Date()), 'programado');
  const { data: planes, error: errorPlanes } = await db.from('plan').select('id_plan').eq('frecuencia_feedback', tipo);
  if (errorPlanes) throw errorPlanes;
  const idsPlan = (planes ?? []).map((p: { id_plan: number }) => p.id_plan);
  if (idsPlan.length === 0) return { periodo, generados: 0, omitidos: 0, fallidos: 0 };

  const { data: usuarios, error } = await db.from('usuario').select('id_usuario')
    .in('id_plan', idsPlan).eq('eliminado', false);
  if (error) throw error;

  let generados = 0, omitidos = 0, fallidos = 0;
  for (const { id_usuario } of (usuarios ?? []) as { id_usuario: string }[]) {
    // Si pg_cron corre dos veces, no se duplica el feedback del mismo periodo.
    const { count } = await db.from('feedback_ia').select('id_feedback', { count: 'exact', head: true })
      .eq('id_usuario', id_usuario).eq('tipo_periodo', tipo).eq('periodo_inicio', periodo.inicio).eq('eliminado', false);
    if ((count ?? 0) > 0) { omitidos++; continue; }
    try {
      await generarParaUsuario(db, id_usuario, periodo);
      generados++;
    } catch (e) {
      fallidos++; // uno que falle no detiene a los demás
      console.error('generar-feedback: falló un usuario', e instanceof Error ? e.message : e);
    }
  }
  return { periodo, generados, omitidos, fallidos };
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CABECERAS });
  if (req.method !== 'POST') return responder(405, { error: 'Usa POST.' });

  const url = Deno.env.get('SUPABASE_URL')!;
  const db = createClient(url, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
  const cuerpo = await req.json().catch(() => ({}));

  // ---- Modo programado (pg_cron, ENT-114)
  const secretoRecibido = req.headers.get('x-cron-secreto');
  if (secretoRecibido !== null) {
    // El secreto vive en Vault (cron_secreto_feedback); el mismo que manda pg_cron.
    // CRON_SECRETO como secreto de la función sigue sirviendo si se quiere poner a mano.
    const secreto = Deno.env.get('CRON_SECRETO') ??
      ((await db.rpc('secreto_cron_feedback')).data as string | null) ?? undefined;
    if (!secreto || secretoRecibido !== secreto) return responder(401, { error: 'Secreto inválido.' });
    if (cuerpo?.tipo !== 'semanal' && cuerpo?.tipo !== 'mensual') return responder(400, { error: 'tipo debe ser semanal o mensual.' });
    try {
      return responder(200, await generarProgramado(db, cuerpo.tipo));
    } catch (e) {
      console.error('generar-feedback: error en modo programado', e instanceof Error ? e.message : e);
      return responder(500, { error: 'No se pudo generar el feedback programado.' });
    }
  }

  // ---- Modo usuario (demo, ENT-115): el id sale del JWT, no del cuerpo.
  const comoUsuario = createClient(url, Deno.env.get('SUPABASE_ANON_KEY')!, {
    global: { headers: { Authorization: req.headers.get('Authorization') ?? '' } },
  });
  const { data: sesion } = await comoUsuario.auth.getUser();
  const usuario = sesion?.user;
  if (!usuario) return responder(401, { error: MENSAJES.sinSesion });
  if (cuerpo?.ahora !== true) return responder(400, { error: 'Manda {"ahora": true} para generar tu feedback.' });

  try {
    // Límite por día (desde la medianoche de Ciudad de México = 06:00 UTC): 1, o 3 para el
    // demo. Cuentan los feedback "hasta hoy" que sí se guardaron: un fallo de Gemini no gasta
    // el del día y el que manda el plan (pg_cron, periodo ya cerrado) tampoco.
    const hoy = fechaCdmx(new Date());
    const { count } = await db.from('feedback_ia').select('id_feedback', { count: 'exact', head: true })
      .eq('id_usuario', usuario.id).eq('periodo_fin', hoy).eq('eliminado', false)
      .gte('generado_en', `${hoy}T06:00:00Z`);
    const esDemo = usuario.email?.toLowerCase() === CORREO_DEMO;
    if (bloquearInmediato(count ?? 0, esDemo)) return responder(429, { error: MENSAJES.limiteHoy, codigo: 'limite_hoy' });

    // Solo si hay algo nuevo desde el último mensaje (si no, diría lo mismo).
    const { data: ultimo } = await db.from('feedback_ia').select('generado_en')
      .eq('id_usuario', usuario.id).eq('eliminado', false).order('generado_en', { ascending: false }).limit(1).maybeSingle();
    if (ultimo && !esDemo && !(await hayNovedades(db, usuario.id, ultimo.generado_en))) {
      return responder(409, { error: MENSAJES.sinNovedades, codigo: 'sin_novedades' });
    }

    const { data: filaUsuario } = await db.from('usuario').select('id_plan').eq('id_usuario', usuario.id).maybeSingle();
    if (!filaUsuario) return responder(400, { error: 'Sincroniza tu cuenta antes de generar tu feedback.' });
    const { data: plan } = await db.from('plan').select('frecuencia_feedback').eq('id_plan', filaUsuario.id_plan).maybeSingle();
    const tipo: TipoPeriodo = plan?.frecuencia_feedback === 'semanal' ? 'semanal' : 'mensual';

    const periodo = calcularPeriodo(tipo, fechaCdmx(new Date()), 'ahora');
    return responder(200, { feedback: await generarParaUsuario(db, usuario.id, periodo) });
  } catch (e) {
    if (e instanceof ErrorFeedback) return responder(e.estado, { error: e.message });
    console.error('generar-feedback: error inesperado', e instanceof Error ? e.message : e);
    return responder(500, { error: 'Algo falló al generar tu feedback. Intenta de nuevo.' });
  }
});
