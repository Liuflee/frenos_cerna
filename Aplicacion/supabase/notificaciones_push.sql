-- Ejecutar después de autenticacion_perfiles.sql en Supabase SQL Editor.
BEGIN;
CREATE TABLE IF NOT EXISTS public.notificacion (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  texto text NOT NULL CHECK (length(btrim(texto)) > 0 AND octet_length(texto) <= 2000),
  fecha timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.dispositivo_push (
  token text PRIMARY KEY CHECK (length(token) BETWEEN 20 AND 4096),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  plataforma text NOT NULL CHECK (plataforma = 'android'),
  actualizado_en timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS dispositivo_push_usuario ON public.dispositivo_push(user_id);

CREATE TABLE IF NOT EXISTS public.entrega_push (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  notificacion_id bigint NOT NULL REFERENCES public.notificacion(id) ON DELETE CASCADE,
  token text NOT NULL REFERENCES public.dispositivo_push(token) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  intentos integer NOT NULL DEFAULT 0,
  disponible_en timestamptz NOT NULL DEFAULT now(),
  enviada_en timestamptz,
  error text,
  UNIQUE(notificacion_id, token)
);
CREATE INDEX IF NOT EXISTS entrega_push_pendiente ON public.entrega_push(disponible_en)
  WHERE enviada_en IS NULL AND intentos < 8;

ALTER TABLE public.notificacion ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.dispositivo_push ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.entrega_push ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.notificacion, public.dispositivo_push, public.entrega_push FROM anon, authenticated;
GRANT SELECT ON public.notificacion TO authenticated;
DROP POLICY IF EXISTS leer_notificaciones ON public.notificacion;
CREATE POLICY leer_notificaciones ON public.notificacion FOR SELECT TO authenticated
  USING ((SELECT public.rol_actual()) IN ('administrador', 'empleado'));
GRANT ALL ON public.notificacion, public.dispositivo_push, public.entrega_push TO service_role;
GRANT USAGE, SELECT ON SEQUENCE public.notificacion_id_seq, public.entrega_push_id_seq TO service_role;

CREATE OR REPLACE FUNCTION public.registrar_dispositivo_push(p_token text, p_plataforma text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF auth.uid() IS NULL OR public.rol_actual() NOT IN ('administrador', 'empleado')
     OR public.rol_actual() IS NULL THEN
    RAISE EXCEPTION 'Sesión sin acceso';
  END IF;
  IF p_plataforma IS DISTINCT FROM 'android' THEN
    RAISE EXCEPTION 'Las notificaciones push solo admiten Android';
  END IF;
  -- Elimina entregas de otra cuenta antes de reasignar un celular compartido.
  DELETE FROM public.entrega_push WHERE token = p_token AND user_id <> auth.uid();
  INSERT INTO public.dispositivo_push(token, user_id, plataforma)
  VALUES (p_token, auth.uid(), p_plataforma)
  ON CONFLICT (token) DO UPDATE SET user_id = EXCLUDED.user_id,
    plataforma = EXCLUDED.plataforma, actualizado_en = now();
END;
$$;
CREATE OR REPLACE FUNCTION public.eliminar_dispositivo_push(p_token text)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  DELETE FROM public.dispositivo_push WHERE token = p_token AND user_id = auth.uid();
$$;

CREATE OR REPLACE FUNCTION public.encolar_notificacion_push()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  INSERT INTO public.entrega_push(notificacion_id, token, user_id)
    SELECT NEW.id, d.token, d.user_id FROM public.dispositivo_push d
    JOIN public.perfil_usuario p ON p.user_id = d.user_id
    WHERE p.rol IN ('administrador', 'empleado');
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS encolar_notificacion_push ON public.notificacion;
CREATE TRIGGER encolar_notificacion_push AFTER INSERT ON public.notificacion
  FOR EACH ROW EXECUTE FUNCTION public.encolar_notificacion_push();

-- Una reserva de cinco minutos evita procesar el mismo envío concurrentemente.
CREATE OR REPLACE FUNCTION public.reclamar_entregas_push()
RETURNS TABLE(id bigint, notificacion_id bigint, token text, texto text, fecha timestamptz, intentos integer)
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  WITH pendientes AS (
    SELECT e.id FROM public.entrega_push e
    JOIN public.dispositivo_push d ON d.token = e.token AND d.user_id = e.user_id
    JOIN public.perfil_usuario p ON p.user_id = d.user_id
    WHERE e.enviada_en IS NULL AND e.intentos < 8 AND e.disponible_en <= now()
      AND p.rol IN ('administrador', 'empleado')
    ORDER BY e.id LIMIT 50 FOR UPDATE OF e SKIP LOCKED
  ), reservadas AS (
    UPDATE public.entrega_push e SET intentos = e.intentos + 1,
      disponible_en = now() + interval '5 minutes'
    FROM pendientes p WHERE e.id = p.id RETURNING e.*
  )
  SELECT r.id, r.notificacion_id, r.token, n.texto, n.fecha, r.intentos
    FROM reservadas r JOIN public.notificacion n ON n.id = r.notificacion_id;
$$;

REVOKE ALL ON FUNCTION public.registrar_dispositivo_push(text,text),
  public.eliminar_dispositivo_push(text), public.encolar_notificacion_push(),
  public.reclamar_entregas_push() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.registrar_dispositivo_push(text,text),
  public.eliminar_dispositivo_push(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reclamar_entregas_push() TO service_role;
COMMIT;
