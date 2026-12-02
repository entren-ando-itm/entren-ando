# features/ia

Dueño: Pablo desde el Sprint 4 (antes Axel). Historias: ENT-57 (función de IA en Supabase), ENT-58 (generar la rutina inicial),
ENT-68 (feedback periódico) y ENT-69 (pantalla de mensajes).

La app nunca llama a la IA directamente: siempre pasa por una función de Supabase, que guarda
la llave de Gemini. Sin red, estas pantallas se desactivan (RNF-02).

## rutina/ (ENT-58)

| Archivo | Para qué |
| --- | --- |
| `rutina_ia_repositorio.dart` | Arma la entrada (sin alias, nombre ni correo), llama a `generar-rutina` con `ServicioRutinaIa`, convierte la respuesta en `PropuestaRutina` y la guarda |
| `pantalla_rutina_ia.dart` | Carga (hasta 30 s), vista previa editable en memoria y guardado con RN-01 |

* Se entra desde Mis ciclos → "Generar con IA" (ruta `/perfil/ciclos/ia`), con `BotonConRed`.
* **No se guarda nada hasta "Guardar rutina".** Se guarda con `RutinasRepositorio.crearCicloCompleto`:
  ciclo con `origen = 'ia'` e `id_solicitud`, sus 7 días, ejercicios y alternativas.
* La `solicitud_ia` local lleva el mismo id que la nube (decisión 13); el motor de sync no la sube.
* Necesita una sesión de Supabase. Con el demo sin `DEMO_PASSWORD` muestra un error claro y
  ofrece crear la rutina a mano.
* En pruebas se cambia la IA con `servicioRutinaIaProvider` o `rutinaIaRepositorioProvider`.

## feedback/ (ENT-69, ENT-115, ENT-116)

| Archivo | Para qué |
| --- | --- |
| `feedback_repositorio.dart` | Lee `feedback_ia` de la base local (del más nuevo al más viejo), marca `leido` con `EscrituraLocal` y llama a `generar-feedback` con `{"ahora": true}` (`ServicioFeedbackIa`) |
| `pantalla_feedback.dart` | Perfil → Mensajes de la IA (`/perfil/feedback`): lista con "Sin leer" y "Estancamiento", hoja con el mensaje completo y "Generar feedback ahora" con `BotonConRed` |

* Los mensajes los crea el servidor (ENT-68) y bajan con la sincronización; la app solo sube `leido`.
* "Generar feedback ahora" llama a la función y después sincroniza para bajar el mensaje nuevo. Máximo 3 al día (lo revisa el servidor).
* `feedbacksSinLeerProvider` da cuántos faltan por leer (lo usa la fila de Perfil; ENT-66 puede usarlo para la notificación).

## Aviso de feedback nuevo (ENT-66)

`feedback/aviso_feedback.dart`: al terminar cada sincronización (app abierta o en segundo plano)
`AvisoFeedback.revisar` busca feedback sin leer que no se hayan avisado y muestra una sola
notificación ("Ya está tu feedback semanal/mensual"). Los ids avisados se guardan por usuario en
shared_preferences. Al tocarla abre `/perfil/feedback`. Si otra parte de la app inicializa
`flutter_local_notifications`, debe pasar `onDidReceiveNotificationResponse:
AvisoFeedback.alTocarNotificacion` para no perder los toques.
