# web_scrapping

La ejecución automática usa exclusivamente CircleCI. GitHub almacena el código.

## Configuración

En CircleCI, configurar el pipeline con formato CircleCI, rama `main` y archivo `.circleci/config.yml`.
Las credenciales se guardan en Project Settings → Environment Variables:
`SITE_USER`, `SITE_PASSWORD`, `MAIL_USER`, `MAIL_PASSWORD`, `SUPABASE_URL` y `SUPABASE_KEY`.
Los nombres se pueden personalizar en `NOMBRES_SECRETOS` de `scrape.py`.
`SITE_CONFIG` permite aportar el JSON de configuración; si falta, se usa `site-config.example.json`.

Para actualizar precios, dejar `CARGA_PRUEBA` y `PRUEBA_GMAIL` ausentes o con valor `0`.
Configurar el horario diario en CircleCI y comprobar que el schedule apunte al pipeline nativo.

El script lee el catálogo, compara por SKU y actualiza únicamente precios que hayan aumentado.
Los informes se publican como artefactos en CircleCI.

## Consulta por SKU

El script lee todos los productos de Supabase por páginas de 500 filas y busca únicamente esos SKU en Italfrenos. No recorre categorías ni genera cargas iniciales.
Acepta solo coincidencias exactas. Las coincidencias con precios distintos, los SKU no encontrados y los precios nulos en Supabase se registran en `revision_sku.json` y no se actualizan.
Una falla técnica interrumpe el recorrido antes de comenzar las actualizaciones. Los aumentos se aplican al finalizar las búsquedas; las escrituras son individuales y pueden quedar parcialmente aplicadas si falla Supabase. Repetir la ejecución es seguro porque cada actualización exige que el precio almacenado sea menor.
El informe SQL conserva los aumentos detectados. La duración depende del número de SKU y la respuesta del proveedor; no se garantiza finalizar 1500 búsquedas en una hora.

## Notificaciones de precios

Ejecutar una vez `notificaciones_precios.sql` en Supabase antes de subir el nuevo script. La función usa `producto(sku, precio, codigo_producto, calidad)`, `calidad_producto(id, nombre_calidad)` y `notificacion(texto)`.
Cada aumento bloquea la fila y guarda precio y notificación en una sola transacción. Un precio igual o superior no genera notificación. Los triggers existentes de notificacion se ejecutan normalmente.
El script necesita una secret key / service_role en CircleCI. `actualizados.json` contiene el arreglo `skus_actualizados` y los detalles confirmados. En caso de interrupción puede haber aumentos anteriores guardados; una respuesta perdida después del commit puede no aparecer en el informe local, pero la notificación queda guardada en Supabase. No hay reintentos automáticos de escritura.
