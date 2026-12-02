# features/nutricion (pestaña Comidas)

Dueño: Ángel. Historias: ENT-45 (registro manual) y ENT-65 (escaneo con IA y límite de 3 por día).

## Qué hay aquí (ENT-45)

| Archivo | Qué hace |
| --- | --- |
| `comidas_repositorio.dart` | `ComidasRepositorio`: comidas del día y totales con `SUM` (calorías y macros) por fecha de Ciudad de México; `agregar`, `editar` y `borrar` (marca `eliminado = 1`) con `EscrituraLocal`. `ValidarComida` con las reglas de captura. `comidasDeHoyProvider` para la pantalla. |
| `pantalla_comidas.dart` | Pestaña Comidas como en `docs/pantallas/06_comidas.png` y `10_comidas_sin_red.png`: total del día, barra de macros, botones y lista. Tocar una comida la edita. |
| `hoja_comida.dart` | Hoja "Registrar comida" / "Editar comida": descripción, calorías y macros opcionales; borrar pide un segundo toque. |
| `escaneo_comida.dart` | ENT-65: `FotoComida.tomar()` (cámara, foto de 1280 px y calidad 70, menos de 1 MB; borra el archivo temporal), `ServicioEscaneo` que llama a `escanear-comida` (25 s), `ResultadoEscaneo`, `ErrorEscaneo` (límite, no es comida, otro) y `CuotaEscaneos` / `cuotaEscaneosProvider` (escaneos de hoy contra `plan.max_escaneos_dia`). |
| `hoja_escaneo.dart` | ENT-110/111: `escanearComida()` abre la hoja "Escanear comida" (nota opcional, Tomar foto, Analizando…) y luego la vista para corregir en `hoja_comida.dart` ("Revisa el escaneo"). Con el límite alcanzado ofrece Registrar a mano o Ver Premium sin abrir la cámara. |

Reglas:

* Calorías enteras y de 0 en adelante. Las macros son opcionales (gramos, con punto o coma).
* No hay meta calórica: no está en la ERS.
* Todo funciona en modo avión. Se guarda con `pendiente_sync = 1` y ENT-44 lo sube a Supabase.
* Después de guardar algo en comidas desde otro módulo: `ref.invalidate(comidasDeHoyProvider)`.

## Para ENT-65 (escaneo con IA)

> **Cambio del 1 de diciembre (PO):** la función de Supabase `escanear-comida` (ENT-109) la hace
> Pablo y ya está en `supabase/functions/escanear-comida`. Aquí solo van la cámara y la pantalla
> (ENT-110 y ENT-111). **No programes otra función ni llames a Gemini desde la app.**
>
> * Llamada: `Supabase.instance.client.functions.invoke('escanear-comida', body: {'imagen_base64': ..., 'mime': 'image/jpeg', 'texto': ...})`
>   con la sesión iniciada; espera máximo 25 s. Foto comprimida a menos de 1 MB y no se guarda.
> * 200: `id_solicitud`, `descripcion`, `calorias`, `proteinas_g`, `carbohidratos_g`, `grasas_g` y
>   `restantes` (escaneos que quedan hoy; `null` en Premium). Se abre la vista para corregir y se
>   guarda `registro_comida` con `origen = 'ia'` y ese `id_solicitud`.
> * Errores: siempre traen `error` en español para mostrarlo tal cual. 429 con
>   `codigo: 'limite_escaneos'` → ofrecer registro manual o Premium; 422 `no_es_comida` (no cuenta);
>   409 `sin_sincronizar`; 400 foto inválida o pesada; 401 sin sesión; 504 la IA no respondió.
> * El límite lo cuenta el servidor (`plan.max_escaneos_dia`); en la app solo se muestra.

* El botón "Escanear con cámara" ya está con `BotonConRed` y `alPresionar: null`; ENT-65 le pone
  la acción y el texto "Escaneos con IA hoy: 1 de 3 · plan Gratuito" debajo.
* Los escaneos del día se cuentan en `solicitud_ia` con `tipo = 'escaneo'`. El usuario demo ya trae
  1 escaneo hoy. Las comidas escaneadas se guardan con `origen = 'ia'` y `id_solicitud`.

## ENT-65 en la app (ENT-110 y ENT-111)

* Con red, "Escanear con cámara" es el botón principal y "Registrar a mano" el secundario
  (`06_comidas.png`); sin red se invierten y el escaneo queda desactivado con su aviso
  (`10_comidas_sin_red.png`). Debajo: "Escaneos con IA hoy: 1 de 3 · plan Gratuito".
* El contador es solo para mostrar: cuenta en `solicitud_ia` los escaneos `completada` desde la
  medianoche de Ciudad de México. El que decide es el servidor (429 `limite_escaneos`).
* Al recibir el 200 se anota la `solicitud_ia` en el celular con el mismo id (aunque no guardes la
  comida, el servidor ya lo contó) y la comida se guarda con `origen = 'ia'` e `id_solicitud`.
* La foto vive solo en memoria: se lee, se borra el archivo temporal de la cámara y se manda en
  base64. Nunca se guarda.
* Paquete nuevo: `image_picker` (cámara y compresión con `maxWidth` e `imageQuality`).
