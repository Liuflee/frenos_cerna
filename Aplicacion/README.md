# Frenos Cerna

## Configuración de Supabase

1. Crea un proyecto en Supabase y abre su SQL Editor.
2. Ejecuta el esquema de `../Base de Datos/db-frenos-cerna_2026-09-12T23_09_07.637Z.sql`.
3. Ejecuta `supabase/codigo_producto_alfanumerico.sql` para permitir los códigos de producto alfanuméricos que usa el formulario y sus ventas.
4. Con las columnas `producto.sku` y `detalle_venta_producto.sku` del esquema vigente, ejecuta `supabase/registrar_venta.sql` en el SQL Editor. La función copia el SKU del inventario al detalle de la venta y descuenta stock dentro de la misma transacción.
5. Ejecuta `supabase/autenticacion_perfiles.sql`. Crea un perfil para cada cuenta autenticada, asigna `empleado` al registrarse y aplica políticas RLS a las tablas usadas por la aplicación.
6. Ejecuta `supabase/administrar_perfiles.sql`. Habilita la eliminación protegida del acceso de dueño/mecánico; no elimina la cuenta Auth ni los datos del negocio.
7. Copia `supabase.example.json` como `supabase.config.json`, reemplaza sus valores con la URL del proyecto y su publishable key, e inicia la aplicación:

```powershell
flutter run --dart-define-from-file=supabase.config.json
```

6. Registra la cuenta que será administradora y, si la confirmación por correo está habilitada, confírmala. Luego asígnale ese rol desde el SQL Editor, sustituyendo el correo:

```sql
UPDATE public.perfil_usuario AS p
SET rol = 'administrador'
FROM auth.users AS u
WHERE p.user_id = u.id
  AND u.email = 'admin@ejemplo.cl';
```

El formulario público nunca permite escoger el rol: las nuevas cuentas siempre quedan como `empleado`. La aplicación carga el perfil autenticado y el rol tipado para poder diferenciar las experiencias por perfil. Las autorizaciones de los datos se aplican también en Supabase mediante RLS; no se debe confiar solo en ocultar controles del frontend.

Para pruebas locales, la pantalla de acceso tiene un botón «Entrar en modo de prueba». Este modo no inicia sesión en Supabase ni habilita operaciones protegidas. Antes de distribuir la app, cambia `habilitarModoPrueba` a `false` en `lib/features/autenticacion/presentation/puerta_autenticacion.dart` para ocultar el botón.

El archivo `supabase.config.json` está excluido de Git. No pongas una `service_role` key en la aplicación. La aplicación mostrará el formulario de autenticación deshabilitado hasta configurar Supabase.

El cliente y los nombres de las tablas están centralizados en `lib/core/data/supabase_database.dart`. Clientes, vehículos, inventario y ventas se consultan desde Supabase; las altas y ediciones usan las columnas definidas en el esquema. El historial de ventas calcula los totales desde sus tablas de detalle.

El esquema no almacena nombre para los productos (se muestra el código de barra o el código), cantidad por línea de venta, fecha ni estado de venta. El importe de cada línea se guarda en `detalle_venta_producto.total`; el IVA se registra como porcentaje (19). Tampoco conserva el dígito verificador `K` del RUT ni ceros iniciales del teléfono porque `rut` y `fono` son enteros; para esos formatos, migra ambas columnas a texto antes de cargar datos reales.

## Asistente Cerna con Gemini Live

En el proyecto de Supabase, configura `GEMINI_API_KEY` en **Edge Functions → Secrets** y despliega la función desde la carpeta de la aplicación con la CLI autenticada:

```powershell
supabase functions deploy cerna-live-token --project-ref TU_PROJECT_REF --no-verify-jwt
```

La función valida la sesión con Supabase Auth y comprueba el rol mediante `rol_actual()`. La clave permanente de Gemini queda en Supabase. Flutter solo recibe un token de un uso para `gemini-3.8-live`. Aplica también `supabase/fecha_registro_ventas.sql` para las consultas por fecha.

En Android, inicia sesión y concede el permiso de micrófono con la app abierta. Cerna mantiene un servicio de micrófono mientras la escucha está activa, incluso al bloquear la pantalla. El botón de pausa detiene la escucha y cerrar sesión libera el micrófono.

Vosk detecta «Oye Cerna» en el dispositivo. En el primer inicio descarga el modelo español (39 MB). La frase abre Gemini Live. Gemini dice «¿Qué necesitas?» y responde a la consulta con la misma voz, Orus. A partir de ese momento se envía la consulta a Gemini. El botón del micrófono permite iniciar manualmente.

En iOS, la escucha funciona con la app visible. Android incluye las bibliotecas de Vosk. Para iOS, ejecuta `dart run vosk_flutter_fixed install -t ios` antes de compilar.

En Android, espera el saludo antes de hacer la consulta:

- «Oye Cerna» → «¿cuánto stock queda del AB guion ciento veintitrés?»
- «Oye Cerna» → «¿cuánto vendimos hoy?»
- «Oye Cerna» → «¿qué kilometraje tiene la patente ABCD12?»
- «Oye Cerna» → «dime las últimas compras del auto ABCD12».
- «Oye Cerna» → «prepara una venta pendiente con dos AB-123 para el RUT 12345678, sin patente». Revisa los datos del aviso y pulsa **Guardar pendiente**. Se conserva como borrador local para la cuenta y el dispositivo, con el flujo habitual de confirmación del pago.

## Notificaciones push de precios del proveedor

Flujo: el webscraping detecta una subida → inserta `texto` en `public.notificacion` → un trigger crea las entregas por celular → Supabase invoca `enviar-notificaciones` → Firebase Cloud Messaging muestra ese texto. La tabla contiene `id` (bigint autogenerado), `texto` (string PostgreSQL `text`) y `fecha` (fecha/hora UTC automática). El envío funciona independientemente de CircleCI y de que Flutter esté abierto. La fecha se presenta según la zona horaria que decida usar el cliente.

Los destinatarios son **todos los celulares registrados de cuentas con perfil empleado o administrador**. Cada celular debe iniciar sesión y aceptar notificaciones una vez. No se envían mensajes históricos a dispositivos registrados después del INSERT. La pantalla existente de reservas conserva su función; las notificaciones de precios aparecen en el sistema del celular.

### 1. Configurar Firebase en Android

1. Crea un proyecto Firebase y habilita **Firebase Cloud Messaging API (HTTP v1)**. Se usa `firebase_messaging` 16.x, cuya API de registro entrega los tokens que espera el endpoint HTTP v1.
2. Registra Android con el application ID real: actualmente `com.example.frenos_cerna`. Descarga `google-services.json` y colócalo en `android/app/google-services.json`. Gradle aplica Google Services cuando existe ese archivo.
3. Ejecuta `flutter pub get`, recompila e instala la app en un celular Android con Google Play Services.

Los archivos de configuración de Firebase están excluidos de Git. No incluyas nunca la cuenta de servicio de Firebase en Flutter. Si falta la configuración nativa, push queda inactivo y la app continúa funcionando.

Referencia de configuración: [Firebase Cloud Messaging para Flutter](https://firebase.google.com/docs/cloud-messaging/flutter/get-started).

### 2. Preparar Supabase y el envío

1. Ejecuta `supabase/autenticacion_perfiles.sql` si aún no se aplicó y luego `supabase/notificaciones_push.sql` en SQL Editor. Este último crea también `dispositivo_push` y `entrega_push`, con RLS y RPC protegidas. Solo el backend puede crear notificaciones o consultar los tokens; Flutter registra/revoca exclusivamente su dispositivo mediante RPC.
2. En Firebase → Project Settings → Service accounts, genera una cuenta de servicio con permiso de envío de FCM. En Supabase → Edge Functions → Secrets agrega:
   - `FIREBASE_SERVICE_ACCOUNT`: el contenido completo del JSON privado de esa cuenta, con `project_id`, `client_email` y `private_key`.
   - `PUSH_WEBHOOK_SECRET`: un secreto aleatorio largo (al menos 32 bytes). Guárdalo también en Vault en el siguiente paso.
3. Despliega desde `Aplicacion` con la CLI autenticada:

```powershell
supabase functions deploy enviar-notificaciones --project-ref TU_PROJECT_REF --no-verify-jwt
```

La función valida su propio encabezado `x-push-secret`; `--no-verify-jwt` permite las invocaciones internas sin JWT de usuario. No es un endpoint público para que Flutter mande mensajes. `SUPABASE_URL` y `SUPABASE_SERVICE_ROLE_KEY` son los secretos del entorno de Supabase; no se pasan a la app.

4. Crea estos secretos en **Supabase Vault** (sustituye los valores; no los subas al repositorio). Si ya existen, actualízalos en Vault en vez de duplicarlos:

```sql
select vault.create_secret(
  'https://TU_PROJECT_REF.supabase.co/functions/v1/enviar-notificaciones',
  'push_function_url'
);
select vault.create_secret('EL_MISMO_PUSH_WEBHOOK_SECRET', 'push_webhook_secret');
```

5. Ejecuta `supabase/activar_notificaciones_push.sql`. Activa `pg_net`, Cron, el trigger de invocación inmediata y un trabajo de recuperación cada minuto. Debes ejecutarlo con el usuario administrador del SQL Editor. No necesitas crear otro Database Webhook desde el panel.

Referencia: [invocaciones programadas y Vault en Supabase](https://supabase.com/docs/guides/functions/schedule-functions).

### 3. Probar antes de conectar CircleCI

Inicia sesión en el celular, concede permiso y espera su registro. En SQL Editor:

```sql
-- Confirma que haya celulares registrados, sin copiar sus tokens.
select plataforma, count(*) from public.dispositivo_push group by plataforma;

-- Este INSERT es suficiente para activar el envío.
insert into public.notificacion (texto)
values ('El producto AB-123 del proveedor subió de $8.000 a $9.000')
returning id, texto, fecha;

-- Estado de entrega (sin exponer tokens).
select notificacion_id, intentos, enviada_en, error, disponible_en
from public.entrega_push order by id desc limit 20;
```

Comprueba el aviso con la app visible, en segundo plano y cerrada normalmente; al tocarlo se abre la app. Android muestra los avisos en primer plano mediante el canal nativo `precios_proveedor`. Prueba también denegar el permiso, reactivarlo en Ajustes y cerrar sesión. La baja del dispositivo se hace antes del logout; si no se puede revocar por un problema de red, el cierre informa un error mediante la operación fallida y debe reintentarse con conexión. Los mensajes ya aceptados por FCM antes del logout pueden llegar todavía.

`enviada_en` significa **aceptada por FCM**, no que el usuario la leyó ni que el sistema operativo garantice su entrega. El ahorro de batería, el bloqueo de notificaciones y la detención forzada pueden impedir o retrasar avisos. El texto puede verse en la pantalla bloqueada según los ajustes del celular.

### 4. Contrato para el futuro webscraping

Cuando CircleCI vuelva a estar disponible, agrega al script un INSERT en `notificacion` **solo cuando `precio_nuevo > precio_anterior`**, después de persistir el nuevo precio. Las bajadas y el primer precio observado no deben generar avisos. El script debe construir el texto con producto, proveedor y ambos precios; `id` y `fecha` no se envían. No se agregó un trigger sobre `producto.precio` porque corresponde al precio del inventario y todavía no tenemos el esquema ni la lógica del proveedor.

Con la API REST de Supabase, el contrato es `POST /rest/v1/notificacion` con JSON `{"texto":"AB-123 de Proveedor X subió de $8.000 a $9.000"}`, encabezados `Content-Type: application/json`, `apikey: <SERVICE_ROLE_KEY>` y `Authorization: Bearer <SERVICE_ROLE_KEY>`. Guarda esa credencial únicamente en el contexto privado de CircleCI; para mínimo privilegio también puedes usar una conexión PostgreSQL con un rol que solo tenga INSERT en la tabla y USAGE en su secuencia. El texto debe ser no vacío y ocupar como máximo 2000 bytes UTF-8 para dejar espacio al resto del payload push.

El INSERT debe participar en la misma transacción que registra el cambio de precio cuando sea posible. El scraper debe evitar duplicar el evento en ejecuciones repetidas: cada INSERT se considera una notificación distinta. Nunca necesita llamar directamente a Firebase ni conocer los tokens de los celulares.

### Reintentos y comprobaciones de desarrollo

Cada invocación reserva hasta 50 entregas durante cinco minutos, evitando que workers simultáneos las reclamen a la vez. Se reintenta por celular con esperas crecientes (1, 2, 4… hasta 60 minutos), máximo ocho intentos. Las entregas aceptadas se conservan y no se reenvían al recuperar otra fallida. Un token `UNREGISTERED` se elimina con sus entregas; otros errores no eliminan el celular. Las entregas que agotaron intentos se pueden revisar por `intentos = 8 AND enviada_en IS NULL`; tras corregir credenciales o permisos, se reactivan administrativamente poniendo `intentos = 0, disponible_en = now()`.

La semántica es de al menos un intento: si FCM acepta el mensaje y el proceso cae antes de confirmar en PostgreSQL, puede repetirse. Un identificador estable agrupa los reintentos de la misma notificación en Android, sin prometer entrega exactamente una vez.

```powershell
flutter analyze
flutter test
deno check --node-modules-dir=none supabase/functions/enviar-notificaciones/index.ts
deno test supabase/functions/enviar-notificaciones/push_test.ts
```

`supabase/tests/notificaciones_push_test.sql` verifica permisos, distribución por celular, reservas, reintentos, validaciones y cambio de cuenta en una base de pruebas; revierte sus datos al finalizar. Los scripts SQL no se aplican automáticamente al proyecto remoto: deben ejecutarse siguiendo el orden anterior. El envío real requiere terminar la configuración de Firebase y Supabase y probarlo en un celular Android. Las notificaciones push se habilitan exclusivamente en Android.

## Ventas pendientes por cuenta

Ejecuta `supabase/ventas_pendientes.sql` en el SQL Editor después de
`supabase/registrar_venta.sql` y despliega la aplicación actualizada.
La tabla nueva usa `auth.users.id` y RLS para separar los borradores de cada
cuenta. No hace falta modificar las tablas existentes del esquema.

Al consultar pendientes con sesión iniciada se importan los borradores locales
de esa cuenta una sola vez por dispositivo. Abre Ventas en el equipo original
con conexión para que sus pendientes aparezcan en los demás. Las copias locales
se conservan como respaldo y no reemplazan versiones remotas ya existentes.
El modo de prueba sigue usando almacenamiento local.

La lista abierta consulta cambios cada 10 segundos. Guardar, editar y consultar
pendientes de una cuenta requiere conexión; un fallo se muestra como error.
Las ediciones desactualizadas se rechazan. El pago bloquea el borrador y registra
venta, stock y comprobante en una sola transacción: reintentar tras perder la
respuesta devuelve el mismo comprobante. Los envíos locales antiguos de resultado
incierto conservan la revisión manual del historial antes de permitir otro cobro.
