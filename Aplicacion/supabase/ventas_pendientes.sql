-- Ejecutar después de registrar_venta.sql.
BEGIN;
CREATE TABLE IF NOT EXISTS public.venta_pendiente (
 usuario_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
 id text NOT NULL,
 datos jsonb NOT NULL CHECK (jsonb_typeof(datos) = 'object' AND datos->>'id' = id),
 creada_en timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY (usuario_id, id)
);
ALTER TABLE public.venta_pendiente ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS pendientes_por_cuenta ON public.venta_pendiente;
CREATE POLICY pendientes_por_cuenta ON public.venta_pendiente FOR ALL TO authenticated
 USING (usuario_id = auth.uid()) WITH CHECK (usuario_id = auth.uid());
REVOKE ALL ON public.venta_pendiente FROM anon;
GRANT SELECT, INSERT, UPDATE ON public.venta_pendiente TO authenticated;
CREATE OR REPLACE FUNCTION public.guardar_venta_pendiente(p_datos jsonb, p_anterior jsonb)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = public AS $$
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Inicia sesión para guardar pendientes.'; END IF;
 IF p_datos->>'id' IS NULL THEN RAISE EXCEPTION 'Falta el identificador de la pendiente.'; END IF;
 IF p_anterior IS NULL THEN
  -- Migración repetible sin sobrescribir ediciones ni comprobantes remotos.
  INSERT INTO public.venta_pendiente (id, datos) VALUES (p_datos->>'id', p_datos)
   ON CONFLICT (usuario_id, id) DO NOTHING;
 ELSE
  UPDATE public.venta_pendiente SET datos = p_datos
   WHERE usuario_id = auth.uid() AND id = p_datos->>'id'
    AND datos = p_anterior AND datos->>'estado' <> 'confirmada';
  IF NOT FOUND THEN
   RAISE EXCEPTION 'La venta cambió en otro dispositivo. Vuelve a abrirla.' USING ERRCODE = '40001';
  END IF;
 END IF;
END;
$$;
CREATE OR REPLACE FUNCTION public.confirmar_venta_pendiente(p_id text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path = public AS $$
DECLARE
 v_datos jsonb;
 v_detalles jsonb;
 v_id integer;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Inicia sesión para confirmar el pago.'; END IF;
 SELECT datos INTO v_datos FROM public.venta_pendiente
  WHERE usuario_id = auth.uid() AND id = p_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'La venta pendiente no existe.'; END IF;
 IF v_datos->>'estado' = 'confirmada' THEN RETURN v_datos->>'id_venta'; END IF;
 IF v_datos->>'estado' <> 'pendiente' THEN
  RAISE EXCEPTION 'Revisa el historial antes de recuperar esta venta.';
 END IF;
 SELECT jsonb_agg(jsonb_build_object('codigo_producto', articulo->>'codigo',
  'cantidad', (articulo->>'cantidad')::integer)) INTO v_detalles
  FROM jsonb_array_elements(v_datos->'articulos') articulo;
 v_id := public.registrar_venta((v_datos->>'rut_cliente')::integer,
  v_datos->>'patente', v_detalles, 19);
 UPDATE public.venta_pendiente SET datos = datos || jsonb_build_object(
  'estado', 'confirmada', 'id_venta', v_id::text)
  WHERE usuario_id = auth.uid() AND id = p_id;
 RETURN v_id::text;
END;
$$;
REVOKE ALL ON FUNCTION public.guardar_venta_pendiente(jsonb, jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.confirmar_venta_pendiente(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.guardar_venta_pendiente(jsonb, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.confirmar_venta_pendiente(text) TO authenticated;
COMMIT;
