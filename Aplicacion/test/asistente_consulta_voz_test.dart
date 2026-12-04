import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:frenos_cerna/features/asistente/acciones_cerna.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:frenos_cerna/features/asistente/consulta_voz.dart';

void main() {
  test('consulta stock y ventas, y rechaza acciones ajenas', () async {
    const usuario = 'usuario-prueba';
    final cliente = SupabaseClient(
      'https://cerna.test',
      'clave-de-prueba',
      httpClient: MockClient((peticion) async {
        const headers = {'content-type': 'application/json'};
        if (peticion.url.path == '/auth/v1/token') {
          // Entrega una sesión de prueba sin autenticarse en producción.
          final cuerpo = jsonEncode({
            'access_token': 'token-de-prueba',
            'refresh_token': 'refresh-prueba',
            'token_type': 'bearer',
            'expires_in': 3600,
            'user': {
              'id': usuario,
              'aud': 'authenticated',
              'created_at': '2026-01-01T00:00:00Z',
            },
          });
          return http.Response(cuerpo, 200, headers: headers);
        }
        if (peticion.method == 'GET' &&
            peticion.url.path == '/rest/v1/producto') {
          expect(peticion.url.queryParameters['stock'], 'eq.0');
          expect(peticion.url.queryParameters['limit'], '10');
          expect(peticion.url.queryParameters['offset'], '10');
          return http.Response(
            jsonEncode([
              {'codigo_producto': 'P-1', 'sku': 'SKU-1', 'stock': 0},
            ]),
            206,
            headers: {...headers, 'content-range': '10-10/11'},
            request: peticion,
          );
        }
        if (peticion.method == 'GET' && peticion.url.path == '/rest/v1/venta') {
          final fechas = peticion.url.queryParametersAll['fecha_registro']!;
          expect(fechas, hasLength(2));
          final hoy = DateTime.now();
          final actual = PeriodoVentasVoz.semana.fechas(hoy);
          final anterior = PeriodoVentasVoz.semanaAnterior.fechas(hoy);
          final esActual = fechas.contains('gte.${actual.desde}');
          expect(
            fechas,
            unorderedEquals(
              esActual
                  ? ['gte.${actual.desde}', 'lt.${actual.hasta}']
                  : ['gte.${anterior.desde}', 'lt.${anterior.hasta}'],
            ),
          );
          return http.Response(
            jsonEncode([
              {
                'id': 1,
                'detalle_venta_producto': [
                  {'total': esActual ? 10000 : 6000},
                ],
                'detalle_venta_servicio': [
                  {'total': esActual ? 5000 : 4000},
                ],
              },
            ]),
            200,
            headers: headers,
            request: peticion,
          );
        }
        if (peticion.method == 'GET' &&
            peticion.url.path == '/rest/v1/cliente') {
          final filtro = peticion.url.queryParameters['nombre'];
          if (filtro == 'ilike.%z__d_%') {
            return http.Response(
              '[]',
              200,
              headers: headers,
              request: peticion,
            );
          }
          expect(
            filtro,
            anyOf('ilike.%__dr__%', 'ilike.%__dr__%s_t_%', 'ilike.%b__j_m__%'),
          );
          return http.Response(
            jsonEncode([
              if (filtro == 'ilike.%b__j_m__%') ...[
                {'rut': 12345680, 'nombre': 'Benjamín Ignacio'},
                {'rut': 12345678, 'nombre': 'benjamin'},
                {'rut': 12345679, 'nombre': 'Benjamón'},
              ] else
                {'rut': 12345678, 'nombre': 'Andrea Soto'},
              if (filtro == 'ilike.%__dr__%')
                {'rut': 87654321, 'nombre': 'Andrea Vidal'},
            ]),
            200,
            headers: headers,
            request: peticion,
          );
        }
        if (peticion.method == 'GET' &&
            peticion.url.path == '/rest/v1/vehiculo_cliente' &&
            peticion.url.queryParameters['rut_cliente'] == 'eq.12345678') {
          return http.Response(
            jsonEncode([
              {'patente': 'ABCD12'},
            ]),
            200,
            headers: headers,
            request: peticion,
          );
        }
        if (peticion.method == 'GET' &&
            peticion.url.path == '/rest/v1/vehiculo_cliente') {
          expect(peticion.url.queryParameters['patente'], 'eq.ABCD12');
          return http.Response(
            jsonEncode({'patente': 'ABCD12', 'kilometraje': 87000}),
            200,
            headers: headers,
            request: peticion,
          );
        }
        fail('Petición inesperada: ${peticion.method} ${peticion.url.path}');
      }),
    );
    addTearDown(cliente.dispose);
    await cliente.auth.signInWithPassword(
      email: 'prueba@example.test',
      password: 'prueba',
    );
    final acciones = AccionesCerna(usuario, cliente: cliente);
    final stock = await acciones.ejecutar('consultar_stock', {
      'modo': 'agotado',
      'pagina': 2,
    }, () => true);
    expect(stock['cantidad'], 11);
    expect(stock['hay_mas'], false);
    expect(stock['productos'], hasLength(1));
    final comparacion = await acciones.ejecutar('consultar_ventas', {
      'periodo': 'comparar_semanas',
    }, () => true);
    expect(comparacion['diferencia_clp'], 5000);
    expect(comparacion['variacion_clp_porcentaje'], 50);
    expect(variacionVentas(5000, 0), isNull);
    final kilometraje = await acciones.ejecutar('consultar_vehiculo', {
      'patente': 'ABCD12',
      'dato': 'kilometraje',
    }, () => true);
    expect(kilometraje, {'patente': 'ABCD12', 'kilometraje': 87000});
    final coincidencias = await acciones.ejecutar('consultar_cliente', {
      'nombre': 'andrea',
    }, () => true);
    expect(coincidencias['requiere_precision'], true);
    expect(coincidencias['coincidencias'], ['Andrea Soto', 'Andrea Vidal']);
    final persona = await acciones.ejecutar('consultar_cliente', {
      'nombre': '  Andrea  Soto  ',
    }, () => true);
    expect(persona['nombre'], 'Andrea Soto');
    expect(persona['vehiculos'], [
      {'patente': 'ABCD12'},
    ]);
    final sinTilde = await acciones.ejecutar('consultar_cliente', {
      'nombre': 'benjamin',
    }, () => true);
    expect(sinTilde['nombre'], 'benjamin');
    expect(sinTilde['requiere_precision'], isNull);
    final conTilde = await acciones.ejecutar('consultar_cliente', {
      'nombre': 'Benjamín',
    }, () => true);
    expect(conTilde, sinTilde);
    final conTildeGrave = await acciones.ejecutar('consultar_cliente', {
      'nombre': 'Benjamìn',
    }, () => true);
    expect(conTildeGrave, sinTilde);
    final sinCoincidencias = await acciones.ejecutar('consultar_cliente', {
      'nombre': 'Zaida',
    }, () => true);
    expect(sinCoincidencias, {'encontrado': false, 'requiere_precision': true});
    final consultaNoAutorizada = await acciones.ejecutar('consultar_stock', {
      'modo': 'agotado',
    }, () => false);
    expect(consultaNoAutorizada, contains('error'));
    final accionInventada = await acciones.ejecutar('gestionar_registro', {
      'accion': 'iniciar',
    }, () => true);
    expect(accionInventada, {'error': 'Acción no disponible'});
  });

  test('genera fechas de calendario con fin exclusivo al cambiar de año', () {
    final ahora = DateTime(2026, 12, 31, 23);
    expect(PeriodoVentasVoz.hoy.fechas(ahora), (
      desde: '2026-12-31',
      hasta: '2027-01-01',
    ));
    expect(PeriodoVentasVoz.mes.fechas(ahora), (
      desde: '2026-12-01',
      hasta: '2027-01-01',
    ));
  });
}
