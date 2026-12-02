// Pruebas de escanear-comida (ENT-109). Correr con:
//   deno test supabase/functions/escanear-comida
import { assertEquals, assertThrows } from 'jsr:@std/assert@1';
import {
  CODIGO_NO_ES_COMIDA,
  construirPrompt,
  ErrorEscaneo,
  errorDeGemini,
  extraerJson,
  fechaCdmx,
  inicioDeHoyUtc,
  MAX_BASE64,
  normalizarResultado,
  restantes,
  validarEntrada,
} from './logica.ts';

const FOTO = 'A'.repeat(400);

Deno.test('validarEntrada acepta JPEG y quita el prefijo data:', () => {
  const e = validarEntrada({ imagen_base64: `data:image/jpeg;base64,${FOTO}`, mime: 'image/jpeg', texto: '  con tortillas  ' });
  assertEquals(e.imagen_base64, FOTO);
  assertEquals(e.texto, 'con tortillas');
  assertEquals(validarEntrada({ imagen_base64: FOTO, mime: 'image/png', texto: '' }).texto, null);
});

Deno.test('validarEntrada rechaza fotos inválidas o muy pesadas', () => {
  const estado = (dato: unknown) => {
    try {
      validarEntrada(dato);
      return 0;
    } catch (e) {
      return (e as ErrorEscaneo).estado;
    }
  };
  assertEquals(estado(null), 400);
  assertEquals(estado({ imagen_base64: FOTO, mime: 'image/gif' }), 400);
  assertEquals(estado({ imagen_base64: 'no es base64 !!!'.repeat(20), mime: 'image/jpeg' }), 400);
  assertThrows(() => validarEntrada({ imagen_base64: 'A'.repeat(MAX_BASE64 + 4), mime: 'image/jpeg' }), ErrorEscaneo, 'muy pesada');
});

Deno.test('el día empieza a medianoche de Ciudad de México', () => {
  // 1 de diciembre 05:59 UTC = 30 de noviembre 23:59 en CDMX.
  assertEquals(fechaCdmx(new Date('2026-12-01T05:59:00Z')), '2026-11-30');
  assertEquals(inicioDeHoyUtc(new Date('2026-12-01T06:00:00Z')), '2026-12-01T06:00:00Z');
});

Deno.test('restantes: Gratuito cuenta, Premium no tiene límite', () => {
  assertEquals(restantes(3, 1), 2);
  assertEquals(restantes(3, 5), 0);
  assertEquals(restantes(null, 10), null);
});

Deno.test('normalizarResultado redondea y limita valores', () => {
  const r = normalizarResultado(extraerJson('```json\n{"es_comida":true,"descripcion":" Tacos de pastor (3) ","calorias":519.6,"proteinas_g":24.26,"carbohidratos_g":48,"grasas_g":-2}\n```'));
  assertEquals(r, { descripcion: 'Tacos de pastor (3)', calorias: 520, proteinas_g: 24.3, carbohidratos_g: 48, grasas_g: 0 });
});

Deno.test('normalizarResultado: sin comida es 422 y una respuesta rota es 502', () => {
  const err = assertThrows(() => normalizarResultado({ es_comida: false, descripcion: 'Un gato', calorias: 0, proteinas_g: 0, carbohidratos_g: 0, grasas_g: 0 }), ErrorEscaneo);
  assertEquals([err.estado, err.codigo], [422, CODIGO_NO_ES_COMIDA]);
  assertEquals(assertThrows(() => normalizarResultado({ es_comida: true, descripcion: '', calorias: 300 }), ErrorEscaneo).estado, 502);
  assertEquals(assertThrows(() => extraerJson('no hay json'), ErrorEscaneo).estado, 502);
});

Deno.test('el prompt incluye el texto del usuario sin romper comillas', () => {
  const p = construirPrompt('con "salsa verde"');
  assertEquals(p.includes(`con 'salsa verde'`), true);
  assertEquals(construirPrompt(null).includes('no agregó texto'), true);
});

Deno.test('errores de Gemini en español', () => {
  assertEquals(errorDeGemini(429).estado, 429);
  assertEquals(errorDeGemini(404).estado, 500);
  assertEquals(errorDeGemini(503).estado, 504);
});
