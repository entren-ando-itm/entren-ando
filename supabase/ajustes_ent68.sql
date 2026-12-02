-- =============================================================================
-- Entren-Ando: feedback periódico con pg_cron · ENT-68 / ENT-114
-- Correr UNA vez en Supabase → SQL Editor, después de desplegar generar-feedback.
--
-- pg_cron llama a la Edge Function con pg_net. La URL del proyecto y el secreto
-- se guardan en Vault (cifrados), nunca en este archivo ni en el repositorio.
-- pg_cron usa UTC: las 6:00 de Ciudad de México son las 12:00 UTC.
-- =============================================================================

-- 1. Extensiones (en Supabase también se pueden activar en Database → Extensions).
CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net;

-- 2. Secretos en Vault. ANTES de correr, cambia los dos valores entre comillas:
--    * la URL de tu proyecto (Project Settings → API → Project URL)
--    * el mismo texto largo y aleatorio que pusiste en el secreto CRON_SECRETO
--      de la función (Edge Functions → Secrets). No lo pegues en el chat.
--    Si ya existen, bórralos primero en Vault o usa vault.update_secret.
SELECT vault.create_secret('https://TU-PROYECTO.supabase.co', 'url_proyecto');
SELECT vault.create_secret('CAMBIA-ESTE-SECRETO', 'cron_secreto_feedback');

-- 3. Función que hace la llamada (así el cron solo dice semanal o mensual).
CREATE OR REPLACE FUNCTION public.llamar_generar_feedback(p_tipo text)
RETURNS bigint
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT net.http_post(
    url     := (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'url_proyecto')
               || '/functions/v1/generar-feedback',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-cron-secreto', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'cron_secreto_feedback')
    ),
    body    := jsonb_build_object('tipo', p_tipo),
    timeout_milliseconds := 120000
  );
$$;
REVOKE ALL ON FUNCTION public.llamar_generar_feedback(text) FROM PUBLIC, anon, authenticated;

-- 4. Programación. cron.schedule con el mismo nombre reemplaza la anterior.
--    Premium (semanal): lunes 12:00 UTC.   Gratuito (mensual): día 1, 12:00 UTC.
SELECT cron.schedule('feedback-semanal', '0 12 * * 1', $$SELECT public.llamar_generar_feedback('semanal')$$);
SELECT cron.schedule('feedback-mensual', '0 12 1 * *', $$SELECT public.llamar_generar_feedback('mensual')$$);

-- Comprobación: deben salir las dos tareas.
SELECT jobname, schedule, command FROM cron.job WHERE jobname LIKE 'feedback-%';

-- Para probar sin esperar al lunes (genera el feedback de la semana pasada):
--   SELECT public.llamar_generar_feedback('semanal');
-- y revisa la respuesta unos segundos después:
--   SELECT status_code, content FROM net._http_response ORDER BY created DESC LIMIT 1;
