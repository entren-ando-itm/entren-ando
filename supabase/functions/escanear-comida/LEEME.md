# escanear-comida (ENT-65 / ENT-109)

Dueño: Pablo. La usa la pestaña Comidas (Ángel, ENT-110 y ENT-111).

Recibe una foto de comida, revisa la cuota del día (RN-02) y le pide a Gemini descripción, calorías
y macros. **La foto no se guarda** ni en el celular ni en Supabase.

## Llamada desde la app

```dart
final r = await Supabase.instance.client.functions.invoke(
  'escanear-comida',
  body: {'imagen_base64': base64Encode(bytes), 'mime': 'image/jpeg', 'texto': textoOpcional},
).timeout(const Duration(seconds: 25));
```

* Foto comprimida a menos de 1 MB (JPEG, PNG o WebP). Se acepta también `data:image/jpeg;base64,...`.
* `texto` opcional (hasta 200 caracteres), por ejemplo "con tortillas de harina".

## Respuestas

| Código | Cuerpo | Qué hace la app |
| --- | --- | --- |
| 200 | `id_solicitud`, `descripcion`, `calorias`, `proteinas_g`, `carbohidratos_g`, `grasas_g`, `restantes` | Abre la vista para corregir y guarda `registro_comida` con `origen = 'ia'` e `id_solicitud`. `restantes` = escaneos que quedan hoy (`null` en Premium). |
| 429 `limite_escaneos` | `error`, `restantes: 0` | Ofrece registro manual o Premium. |
| 422 `no_es_comida` | `error` | Pide otra foto; no cuenta para el límite. |
| 409 `sin_sincronizar` | `error` | La cuenta aún no está en la nube. |
| 400 / 401 / 500 / 502 / 504 | `error` | Mostrar `error` tal cual y ofrecer registro manual. |

Todos los errores traen `error` en español listo para mostrarse.

## Reglas

* Solo cuentan los escaneos **completados** desde la medianoche de Ciudad de México
  (`solicitud_ia` con `tipo = 'escaneo'`, `estado = 'completada'`). El máximo sale de
  `plan.max_escaneos_dia` (NULL = ilimitado), nunca de un número fijo.
* La cuota se revisa en el servidor antes de llamar a Gemini.
* Gemini piensa poco (`thinkingLevel: low`) y tiene 20 s (la ERS pide menos de 20 s).

## Publicar y probar

* `supabase functions deploy escanear-comida` (con JWT). Secretos: `GEMINI_API_KEY` y, opcional,
  `GEMINI_MODELO`.
* `deno test supabase/functions/escanear-comida` (sin red: la lógica está en `logica.ts`).
