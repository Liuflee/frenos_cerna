enum ConsultaVoz {
  sinStock('Productos sin stock'),
  stockBajo('Productos con stock bajo'),
  stockPorCodigo('Stock por código'),
  ventas('Ventas');

  const ConsultaVoz(this.titulo);

  final String titulo;
}

enum PeriodoVentasVoz {
  hoy('de hoy'),
  ayer('de ayer'),
  semana('de los últimos siete días'),
  semanaAnterior('de los siete días previos'),
  mes('de este mes');

  const PeriodoVentasVoz(this.etiqueta);
  final String etiqueta;

  ({String desde, String hasta}) fechas(DateTime ahora) {
    DateTime dia(int desplazamiento) =>
        DateTime(ahora.year, ahora.month, ahora.day + desplazamiento);
    final inicio = switch (this) {
      hoy => dia(0),
      ayer => dia(-1),
      semana => dia(-6),
      semanaAnterior => dia(-13),
      mes => DateTime(ahora.year, ahora.month),
    };
    final fin = switch (this) {
      ayer => dia(0),
      semanaAnterior => dia(-6),
      _ => dia(1),
    };
    String fecha(DateTime dia) => dia.toIso8601String().split('T').first;
    return (desde: fecha(inicio), hasta: fecha(fin));
  }
}

// Sin ventas en el período base no hay una variación porcentual válida.
double? variacionVentas(num actual, num anterior) =>
    anterior == 0 ? null : (actual - anterior) / anterior * 100;
