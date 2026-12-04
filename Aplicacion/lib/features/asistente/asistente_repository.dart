import 'package:frenos_cerna/core/data/supabase_database.dart';
import 'package:frenos_cerna/features/ventas/data/ventas_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'consulta_voz.dart';

typedef ProductoConsultado = ({
  String codigo,
  String sku,
  String tipo,
  int stock,
});

class AsistenteRepository {
  const AsistenteRepository([this._clienteConfigurado]);

  final SupabaseClient? _clienteConfigurado;
  SupabaseClient get _cliente => _clienteConfigurado ?? SupabaseDatabase.client;

  static const _camposProducto =
      'codigo_producto, sku, stock, tipo_producto(nombre_tipo)';

  Future<ProductoConsultado?> consultarCodigo(
    String codigo,
    String usuarioId, {
    bool porSku = false,
  }) async {
    final cliente = _cliente;
    final columna = porSku ? 'sku' : 'codigo_producto';
    _comprobarSesion(cliente, usuarioId);
    final fila = await cliente
        .from(SupabaseTables.productos)
        .select(_camposProducto)
        .eq(columna, codigo)
        .maybeSingle();
    _comprobarSesion(cliente, usuarioId);
    if (fila != null) return _producto(fila);

    // El dictado puede cambiar las mayúsculas del identificador.
    final variantes = {codigo.toUpperCase(), codigo.toLowerCase()}
      ..remove(codigo);
    if (variantes.isEmpty) return null;
    final coincidencias = await cliente
        .from(SupabaseTables.productos)
        .select(_camposProducto)
        .inFilter(columna, variantes.toList())
        .limit(2);
    _comprobarSesion(cliente, usuarioId);
    if (coincidencias.length > 1) {
      throw StateError('El código coincide con más de un producto.');
    }
    return coincidencias.isEmpty ? null : _producto(coincidencias.single);
  }

  Future<({int cantidad, double total})> consultarVentas(
    PeriodoVentasVoz periodo,
    String usuarioId, {
    DateTime? ahora,
  }) async {
    final cliente = _cliente;
    final fechas = periodo.fechas(ahora ?? DateTime.now());
    var cantidad = 0;
    var total = 0.0;
    int? ultimoId;
    const pagina = 200;
    while (true) {
      _comprobarSesion(cliente, usuarioId);
      var peticion = cliente
          .from(SupabaseTables.ventas)
          .select(
            'id, detalle_venta_producto(total), detalle_venta_servicio(total)',
          )
          .gte('fecha_registro', fechas.desde)
          .lt('fecha_registro', fechas.hasta);
      if (ultimoId != null) peticion = peticion.gt('id', ultimoId);
      final filas = await peticion.order('id').limit(pagina);
      _comprobarSesion(cliente, usuarioId);
      for (final fila in filas) {
        total += VentaRegistro.fromJson(fila).total;
      }
      cantidad += filas.length;
      if (filas.length < pagina) return (cantidad: cantidad, total: total);
      ultimoId = filas.last['id'] as int;
    }
  }

  ProductoConsultado _producto(Map<String, dynamic> fila) => (
    codigo: fila['codigo_producto']?.toString() ?? '',
    sku: fila['sku']?.toString() ?? '',
    tipo: (fila['tipo_producto'] as Map?)?['nombre_tipo']?.toString() ?? '',
    stock: (fila['stock'] as num).toInt(),
  );

  Future<({int cantidad, List<ProductoConsultado> productos})> consultar(
    ConsultaVoz consulta,
    String usuarioId, {
    int pagina = 1,
  }) async {
    final cliente = _cliente;
    _comprobarSesion(cliente, usuarioId);
    final peticion = cliente
        .from(SupabaseTables.productos)
        .select(_camposProducto);
    final filtrada = switch (consulta) {
      ConsultaVoz.sinStock => peticion.eq('stock', 0),
      ConsultaVoz.stockBajo => peticion.gt('stock', 0).lte('stock', 5),
      ConsultaVoz.stockPorCodigo ||
      ConsultaVoz.ventas => throw ArgumentError.value(consulta, 'consulta'),
    };
    final desde = (pagina - 1) * 10;
    // Supabase calcula el total y solo devuelve la página pedida.
    final resultado = await filtrada
        .order('codigo_producto')
        .order('sku')
        .range(desde, desde + 9)
        .count(CountOption.exact);
    _comprobarSesion(cliente, usuarioId);
    return (
      cantidad: resultado.count,
      productos: resultado.data.map(_producto).toList(),
    );
  }

  void _comprobarSesion(SupabaseClient cliente, String usuarioId) {
    if (cliente.auth.currentUser?.id != usuarioId) {
      throw StateError('Vuelve a iniciar sesión para consultar los datos.');
    }
  }
}
