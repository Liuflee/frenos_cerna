-- Ejecutar después de notificaciones_push.sql, desplegar enviar-notificaciones
-- y crear los secretos push_function_url y push_webhook_secret en Vault.
CREATE EXTENSION IF NOT EXISTS pg_net WITH SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS pg_cron;

CREATE OR REPLACE FUNCTION public.invocar_notificaciones_push()
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  url text;
  secreto text;
BEGIN
  SELECT decrypted_secret INTO url FROM vault.decrypted_secrets WHERE name = 'push_function_url';
  SELECT decrypted_secret INTO secreto FROM vault.decrypted_secrets WHERE name = 'push_webhook_secret';
  IF url IS NULL OR secreto IS NULL THEN
    RAISE WARNING 'Faltan secretos de push en Vault; los envíos permanecen en cola';
    RETURN;
  END IF;
  PERFORM net.http_post(url := url,
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', secreto),
    body := '{}'::jsonb, timeout_milliseconds := 10000);
END;
$$;
CREATE OR REPLACE FUNCTION public.despertar_notificaciones_push()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM public.invocar_notificaciones_push();
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  -- Una avería del webhook nunca pierde la notificación ni impide el INSERT.
  RAISE WARNING 'No se pudo invocar push; Cron reintentará';
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.invocar_notificaciones_push(),
  public.despertar_notificaciones_push() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS despertar_notificaciones_push ON public.notificacion;
CREATE TRIGGER despertar_notificaciones_push AFTER INSERT ON public.notificacion
  FOR EACH STATEMENT EXECUTE FUNCTION public.despertar_notificaciones_push();
-- El mismo nombre actualiza el trabajo existente al ejecutar de nuevo el script.
SELECT cron.schedule('enviar-notificaciones-push', '* * * * *',
  $$SELECT public.invocar_notificaciones_push();$$);
