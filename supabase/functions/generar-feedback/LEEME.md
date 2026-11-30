# generar-feedback (ENT-68: ENT-113, ENT-114, ENT-115)

Genera el mensaje de feedback de la IA y lo guarda en `feedback_ia`. La app lo
recibe en la siguiente sincronización (`bajarCambios` compara `actualizado_en`).

## Cómo funciona

1. Junta los datos del periodo: sesiones (días por color y comentarios), series
   hechas (`completada_en` no nulo) y las notas de lesiones del perfil.
2. `logica.ts` calcula todo: días por color, volumen por ejercicio y
   **estancamiento** (mismo peso máximo 3 semanas seguidas). Gemini no hace cuentas.
3. Si no hubo entrenamientos, guarda un mensaje fijo **sin llamar a Gemini**.
4. Si sí hubo, pide a Gemini un mensaje corto (`{"mensaje": "..."}`) y registra
   la llamada en `solicitud_ia` (tipo `feedback`).
5. Guarda en `feedback_ia`; `detecto_estancamiento` sale del código.

## Modos

| Modo | Quién llama | Cuerpo | Periodo |
| --- | --- | --- | --- |
| Usuario (demo, ENT-115) | La app, con el JWT | `{"ahora": true}` | Hasta hoy: 7 días (Premium) o 30 días (Gratuito) |
| Programado (ENT-114) | pg_cron, cabecera `x-cron-secreto` | `{"tipo": "semanal"}` o `{"tipo": "mensual"}` | Semana (lunes–domingo) o mes anterior cerrado |

El modo programado no repite el feedback de un periodo que ya existe, y si un
usuario falla sigue con los demás. Responde `{periodo, generados, omitidos, fallidos}`.

## Códigos

| Código | Cuándo |
| --- | --- |
| 400 | Falta `ahora` o `tipo`, o el usuario no se ha sincronizado |
| 401 | Sin sesión o secreto de cron inválido |
| 429 | Ya usó sus 3 generaciones de hoy (`codigo: "limite_hoy"`) o se acabó la cuota de Gemini |
| 500 | Falta configurar la llave o algo falló en el servidor |
| 502 | Gemini respondió algo que no se pudo leer |
| 504 | Gemini no respondió a tiempo |

## Secretos (Edge Functions → Secrets)

* `GEMINI_API_KEY`: la misma de `generar-rutina`.
* `CRON_SECRETO` (opcional): si no existe, la función lee el secreto de Vault con
  `secreto_cron_feedback()` (solo `service_role`). El secreto se genera en Vault
  (`cron_secreto_feedback`) y nadie tiene que copiarlo.

## Desplegar y probar

Va con `--no-verify-jwt` porque pg_cron llama sin JWT (solo con `x-cron-secreto`); sin esa
opción Supabase rechaza la llamada con 401 antes de llegar a la función. El modo usuario
sigue protegido: la función revisa el JWT con `auth.getUser()` y sin sesión responde 401.

```
supabase functions deploy generar-feedback --no-verify-jwt
deno test supabase/functions/generar-feedback
```

Después corre `supabase/ajustes_ent68.sql` en el SQL Editor.
