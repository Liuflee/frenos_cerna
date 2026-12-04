
import 'package:frenos_cerna/shared/widgets/navegacion_inferior.dart';
import 'package:frenos_cerna/core/tema/paleta_taller.dart';
import 'package:frenos_cerna/core/data/supabase_database.dart'; // Consulta el vínculo real entre vehículo y cliente.
import 'package:frenos_cerna/features/clientes/pagina_clientes.dart'; // Construye el cliente recuperado.
import 'package:frenos_cerna/features/clientes/pagina_ver_cliente.dart'; // Abre la consulta del cliente vinculado.
// Importa la tabla compartida para los registros de detalle.
import 'package:frenos_cerna/shared/widgets/tabla_datos.dart';
// Importa la barra superior común a las páginas.
import 'package:frenos_cerna/shared/widgets/barra_superior.dart';
// Importa las cartas que conservan las acciones de la página.
import 'package:frenos_cerna/shared/widgets/carta_navegacion.dart';
import 'package:material_ui/material_ui.dart';
import 'package:frenos_cerna/features/ventas/data/ventas_repository.dart';
import 'package:frenos_cerna/features/ventas/presentation/pagina_detalle_venta.dart';
import 'package:frenos_cerna/features/vehiculos/pagina_vehiculos.dart';
import 'package:frenos_cerna/shared/widgets/menu_lateral.dart';

// ============================================================================
// INTERFAZ DE LA PÁGINA
// ============================================================================
class PaginaDetalleVehiculo extends StatefulWidget {
  final HistorialVehiculo vehiculo;

  const PaginaDetalleVehiculo({super.key, required this.vehiculo});

  @override
  State<PaginaDetalleVehiculo> createState() => _PaginaDetalleVehiculoState();
}

class _PaginaDetalleVehiculoState extends State<PaginaDetalleVehiculo> {
  List<VentaRegistro> _ventas = [];
  bool _cargando = true;
  String? _error;

  // Colores de cabecera que se alternan entre las columnas.
  static const Color _rojoClaro = Color.fromARGB(255, 253, 116, 116);
  static const Color _rojoOscuro = Color.fromARGB(255, 207, 81, 81);

  @override
  void initState() {
    super.initState();
    _cargarVentas();
  }

  Future<void> _cargarVentas() async {
    try {
      final ventas = await VentaRegistro.obtenerPorPatente(widget.vehiculo.id);
      if (!mounted) return;
      setState(() {
        _ventas = ventas;
        _cargando = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _cargando = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _verCliente() async {
    // Recupera el cliente por la relación del vehículo seleccionado.
    try {
      // Conserva la vista si el vehículo no tiene un cliente válido.
      final vehiculo = await SupabaseDatabase.client
          .from(SupabaseTables.vehiculos)
          .select('rut_cliente')
          .eq('patente', widget.vehiculo.id)
          .single(); // Consulta la patente exacta sin buscar por nombres repetidos.
      final datos = await SupabaseDatabase.client
          .from(SupabaseTables.clientes)
          .select('rut, nombre, fono, vehiculo_cliente(patente)')
          .eq('rut', vehiculo['rut_cliente'])
          .single(); // Recupera la información del cliente vinculado.
      if (!mounted) return; // Evita navegar desde una página cerrada.
      Navigator.push(
        context,
        MaterialPageRoute(
          settings: const RouteSettings(name: '/clients/view'),
          builder: (context) =>
              PaginaVerCliente(cliente: Cliente.fromJson(datos)),
        ),
      ); // Abre la página de consulta sin habilitar edición.
    } catch (error) {
      // Informa fallos reales sin abrir otro cliente.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('No se pudo abrir el cliente del vehículo: $error'),
          ),
        ); // Permite volver a intentarlo.
      }
    } // Finaliza la recuperación del perfil.
  } // Finaliza la ruta de Ver cliente.

  @override
  Widget build(BuildContext context) => PaginaTematica(builder: _pagina);

  Widget _pagina(BuildContext context) {
    final esPantallaGrande = DimensionesNavegacion.anchoMenuEn(context) > 0;

    // Limpiamos los saltos de línea del nombre del vehículo para el título
    final nombreVehiculoLimpio = widget.vehiculo.vehiculoNombre.replaceAll(
      '\n',
      ' ',
    );

    return Scaffold(
      backgroundColor: PaletaTaller.de(context).fondo,
      appBar: PreferredSize(
        // Comparte el diez por ciento de altura con la página principal.
        preferredSize: Size.fromHeight(
          DimensionesNavegacion.altoBarra(MediaQuery.sizeOf(context).width),
        ),
        child: SizedBox(
          height: DimensionesNavegacion.altoBarra(
            MediaQuery.sizeOf(context).width,
          ),
          child: BarraSuperior(
            tituloPagina: nombreVehiculoLimpio,
          ), // Reutiliza el encabezado de Inicio.
        ),
      ),
      drawer: MenuLateral.desplegable(context, activo: 'Vehiculos'),
      bottomNavigationBar: NavegacionInferior.para(
        context,
        activo: 'Vehiculos',
        esRaizSeccion: false,
      ),
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (esPantallaGrande)
            SizedBox(
              width: DimensionesNavegacion.anchoMenu(
                MediaQuery.sizeOf(context).width,
              ),
              child: const MenuLateral(activo: 'Vehiculos'),
            ),

          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(30.0),
              // Usamos Flex (Row o Column) dependiendo del tamaño de la pantalla
              child: esPantallaGrande
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 3,
                          child: _construirColumnaIzquierda(context),
                        ),
                        const SizedBox(width: 40),
                        Expanded(
                          flex: 2,
                          child: _construirColumnaDerecha(context),
                        ),
                      ],
                    )
                  : Column(
                      children: [
                        _construirColumnaIzquierda(context),
                        const SizedBox(height: 40),
                        _construirColumnaDerecha(context),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================================
  // COLUMNA IZQUIERDA (Botón, Detalles de servicio, Tabla de compras)
  // ============================================================================
  Widget _construirColumnaIzquierda(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CartaNavegacion.accion(
          // Conserva las medidas y la función de la acción original.
          tipoBoton: 'elevated',

          onPressed: () => Navigator.pop(context),
          icon: Icon(
            Icons.keyboard_return,
            color: PaletaTaller.de(context).adaptar(Colors.black, tinta: true),
          ),
          label: Text(
            'VOLVER A HISTORIAL',
            style: TextStyle(
              color: PaletaTaller.de(context)
                  .adaptar(Colors.black, tinta: true),
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: PaletaTaller.de(context)
                .adaptar(Color(0xFFF2A0A0)),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
          ),
        ),
        const SizedBox(height: 30),

        // El esquema solo conserva el kilometraje actual del vehículo.
        Container(
          width: double.infinity,
          color: PaletaTaller.de(context).adaptar(Colors.grey[300]!),
          padding: const EdgeInsets.all(15.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'KILOMETRAJE: ${widget.vehiculo.total.toStringAsFixed(0)} km',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 40),

        const Text(
          'COMPRAS PARA VEHÍCULO',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 20),

        if (_error != null)
          Text('Error al cargar ventas: $_error')
        else if (_cargando)
          const Center(child: CircularProgressIndicator())
        else
          SizedBox(
            width: double.infinity,
            height: 350,
            child: TablaDatos(
              mostrarControles: false,

              // Encabezados visibles de la tabla.
              nombresColumnas: const [
                'PRODUCTOS / SERVICIOS',
                'TOTAL',
                'VER',
              ],

              // Campos de cada columna (vacío si la celda es personalizada).
              camposColumnas: const [
                'productos',
                'total',
                '',
              ],

              // Ancho proporcional de cada columna.
              anchosColumnas: const [
                450,
                150,
                100,
              ],

              // Colores de cabecera alternando entre los dos rojos.
              coloresEncabezados: const [
                _rojoClaro,
                _rojoOscuro,
                _rojoClaro,
              ],

              filas: _ventas.map((venta) {
                return <String, dynamic>{
                  'productos': venta.productosResumen,
                  'total':
                      '\$${venta.total.toStringAsFixed(0).replaceAll(RegExp(r'\B(?=(\d{3})+(?!\d))'), '.')}',
                  'venta': venta,
                };
              }).toList(),

              celdasPersonalizadas: {
                // Columna 0: productos y servicios de la venta.
                0: (context, fila) {
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      fila['productos'].toString(),
                      style: const TextStyle(fontSize: 16),
                    ),
                  );
                },

                // Columna 1: total de la venta.
                1: (context, fila) {
                  return Text(
                    fila['total'].toString(),
                    style: const TextStyle(fontSize: 16),
                  );
                },

                // Columna 2: botón para consultar el detalle de la venta.
                2: (context, fila) {
                  final venta = fila['venta'] as VentaRegistro;

                  return CartaNavegacion.accion(
                    // Conserva las medidas y la función de la acción original.
                    tipoBoton: 'icon',

                    child: Icon(
                      Icons.search,
                      size: 30,
                      color: PaletaTaller.de(context)
                          .adaptar(Colors.black, tinta: true),
                    ),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => PaginaDetalleVenta(
                          idVenta: venta.id,
                          clienteNombre: venta.clienteNombre,
                          vehiculoNombre: venta.vehiculoNombre,
                          total: venta.total,
                          fecha: venta.fecha,
                          desdeHistorial: true,
                        ),
                      ),
                    ),
                  );
                },
              },
            ),
          ),
      ],
    );
  }

  // ============================================================================
  // COLUMNA DERECHA (Perfil del cliente y vehículo)
  // ============================================================================
  Widget _construirColumnaDerecha(BuildContext context) {
    final nombreVehiculoLimpio = widget.vehiculo.vehiculoNombre.replaceAll(
      '\n',
      ' ',
    );

    return Column(
      children: [
        CircleAvatar(
          radius: 70,
          backgroundColor: PaletaTaller.de(context).adaptar(Color(0xFFD96363)),
          child: Icon(
            Icons.person_outline,
            size: 80,
            color: PaletaTaller.de(context).adaptar(Colors.black, tinta: true),
          ),
        ),
        const SizedBox(height: 20),

        // Tarjeta de información del cliente y vehículo
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            border: Border.all(color: Colors.transparent),
          ),
          child: Column(
            children: [
              // Sección superior (Roja)
              Container(
                width: double.infinity,
                color: PaletaTaller.de(context).adaptar(const Color.fromARGB(255, 255, 105, 102)!),
                padding: const EdgeInsets.all(20.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'NOMBRE DE CLIENTE:',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: PaletaTaller.de(context).adaptar(Colors.black),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      widget.vehiculo.clienteNombre,
                      style: TextStyle(
                        fontSize: 22,
                        color: PaletaTaller.de(context)
                            .adaptar(Colors.black, tinta: true),
                      ),
                    ),
                  ],
                ),
              ),
              // Sección inferior (Gris)
              Container(
                width: double.infinity,
                color: PaletaTaller.de(context).adaptar(Colors.grey[400]!),
                padding: const EdgeInsets.all(20.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'TIPO DE AUTO:',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: PaletaTaller.de(context).adaptar(Colors.black),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      nombreVehiculoLimpio,
                      style: TextStyle(
                        fontSize: 22,
                        color: PaletaTaller.de(context)
                            .adaptar(Colors.black, tinta: true),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 30),

        CartaNavegacion.accion(
          // Conserva las medidas y la función de la acción original.
          tipoBoton: 'elevated',

          onPressed: _verCliente, // Abre el cliente real del vehículo.
          icon: Icon(
            Icons.search,
            color: PaletaTaller.de(context).adaptar(Colors.black, tinta: true),
            size: 30,
          ),
          label: Text(
            'VER CLIENTE',
            style: TextStyle(
              color: PaletaTaller.de(context)
                  .adaptar(Colors.black, tinta: true),
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: PaletaTaller.de(context)
                .adaptar(Color(0xFFB7B7B7)),
            padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 15),
          ),
        ),
      ],
    );
  }
}
