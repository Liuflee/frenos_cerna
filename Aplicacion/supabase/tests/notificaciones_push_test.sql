-- Ejecutar en una base de pruebas después de notificaciones_push.sql.
-- Todos los datos se revierten al finalizar.
BEGIN;
INSERT INTO auth.users(id, email) VALUES
  ('00000000-0000-0000-0000-000000000001', 'push-test-1@example.invalid'),
  ('00000000-0000-0000-0000-000000000002', 'push-test-2@example.invalid');
INSERT INTO public.perfil_usuario(user_id, nombre, rol) VALUES
  ('00000000-0000-0000-0000-000000000001', 'Prueba 1', 'empleado'),
  ('00000000-0000-0000-0000-000000000002', 'Prueba 2', 'administrador')
ON CONFLICT (user_id) DO NOTHING;
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
SET LOCAL ROLE authenticated;
SELECT public.registrar_dispositivo_push('token-prueba-android-00001', 'android');
SELECT public.registrar_dispositivo_push('token-prueba-android-00002', 'android');
-- Registrar de nuevo no duplica el dispositivo.
SELECT public.registrar_dispositivo_push('token-prueba-android-00001', 'android');
DO $$ BEGIN
  BEGIN
    INSERT INTO public.notificacion(texto) VALUES ('No permitido desde la app');
    RAISE EXCEPTION 'La app puede crear notificaciones';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM token FROM public.dispositivo_push;
    RAISE EXCEPTION 'Los tokens están expuestos';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM * FROM public.reclamar_entregas_push();
    RAISE EXCEPTION 'La app puede despachar notificaciones';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;
RESET ROLE;

DO $$
DECLARE n bigint; cantidad integer;
BEGIN
  INSERT INTO public.notificacion(texto) VALUES ('El proveedor subió AB-123 de $8000 a $9000') RETURNING id INTO n;
  SELECT count(*) INTO cantidad FROM public.entrega_push WHERE notificacion_id = n;
  ASSERT cantidad = 2, 'Debe crear una entrega por celular';
  SELECT count(*) INTO cantidad FROM public.reclamar_entregas_push() WHERE notificacion_id = n;
  ASSERT cantidad = 2, 'Debe reservar las dos entregas';
  SELECT count(*) INTO cantidad FROM public.reclamar_entregas_push() WHERE notificacion_id = n;
  ASSERT cantidad = 0, 'No debe repetir entregas reservadas';
  UPDATE public.entrega_push SET enviada_en = now() WHERE notificacion_id = n AND token = 'token-prueba-android-00001';
  UPDATE public.entrega_push SET disponible_en = now() - interval '1 second' WHERE notificacion_id = n;
  SELECT count(*) INTO cantidad FROM public.reclamar_entregas_push() WHERE notificacion_id = n;
  ASSERT cantidad = 1, 'Solo debe reintentar la entrega fallida';
  UPDATE public.entrega_push SET intentos = 8, disponible_en = now() WHERE notificacion_id = n;
  SELECT count(*) INTO cantidad FROM public.reclamar_entregas_push() WHERE notificacion_id = n;
  ASSERT cantidad = 0, 'Debe respetar el límite de intentos';
  BEGIN
    INSERT INTO public.notificacion(texto) VALUES ('  ');
    RAISE EXCEPTION 'Permitió un mensaje vacío';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  BEGIN
    INSERT INTO public.notificacion(texto) VALUES (repeat('á', 1001));
    RAISE EXCEPTION 'Permitió un mensaje demasiado grande para push';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
END $$;

-- Otra cuenta no puede desregistrar el celular, pero sí vincularlo al iniciar sesión.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', true);
SET LOCAL ROLE authenticated;
SELECT public.eliminar_dispositivo_push('token-prueba-android-00002');
RESET ROLE;
DO $$ BEGIN
  ASSERT EXISTS (SELECT 1 FROM public.dispositivo_push WHERE token = 'token-prueba-android-00002'),
    'Una cuenta no debe desregistrar celulares ajenos';
END $$;
SET LOCAL ROLE authenticated;
SELECT public.registrar_dispositivo_push('token-prueba-android-00002', 'android');
RESET ROLE;
DO $$ BEGIN
  ASSERT NOT EXISTS (SELECT 1 FROM public.entrega_push WHERE token = 'token-prueba-android-00002'),
    'Una cuenta nueva no debe recibir entregas de la anterior';
END $$;
SET LOCAL ROLE authenticated;
SELECT public.eliminar_dispositivo_push('token-prueba-android-00002');
RESET ROLE;
DO $$ BEGIN
  ASSERT NOT EXISTS (SELECT 1 FROM public.dispositivo_push WHERE token = 'token-prueba-android-00002'),
    'Cerrar sesión debe eliminar el dispositivo';
END $$;
ROLLBACK;
