/// Lee el texto que guarda `generar-feedback` (decisión del PO del 30/11):
///
///   Titular de una línea
///   ## Lo que hiciste bien
///   - logro
///   ## Para la próxima
///   - [entrenamiento] sugerencia
///
/// Un mensaje viejo (un solo párrafo) queda completo como titular, sin secciones.
class MensajeFormateado {
  const MensajeFormateado({required this.titular, required this.logros, required this.sugerencias});

  final String titular;
  final List<String> logros;
  final List<Sugerencia> sugerencias;

  factory MensajeFormateado.desde(String texto) {
    final lineas = texto.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    if (lineas.isEmpty) return const MensajeFormateado(titular: '', logros: [], sugerencias: []);
    final titular = <String>[];
    final logros = <String>[];
    final sugerencias = <Sugerencia>[];
    String? seccion;
    for (final linea in lineas) {
      if (linea.startsWith('## ')) {
        seccion = linea.contains('próxima') ? 'sugerencias' : 'logros';
        continue;
      }
      final esVineta = linea.startsWith('- ');
      final contenido = esVineta ? linea.substring(2).trim() : linea;
      if (seccion == 'logros' && esVineta) {
        logros.add(contenido);
      } else if (seccion == 'sugerencias' && esVineta) {
        sugerencias.add(Sugerencia.desde(contenido));
      } else if (seccion == null) {
        titular.add(contenido);
      }
    }
    return MensajeFormateado(titular: titular.join(' '), logros: logros, sugerencias: sugerencias);
  }
}

enum TipoSugerencia { entrenamiento, comida, constancia }

class Sugerencia {
  const Sugerencia(this.tipo, this.texto);

  final TipoSugerencia tipo;
  final String texto;

  /// "[comida] Suma un huevo al desayuno." → comida + texto.
  factory Sugerencia.desde(String linea) {
    final coincide = RegExp(r'^\[(\w+)\]\s*(.*)$').firstMatch(linea);
    if (coincide == null) return Sugerencia(TipoSugerencia.entrenamiento, linea);
    final tipo = TipoSugerencia.values.where((t) => t.name == coincide.group(1)).firstOrNull ??
        TipoSugerencia.entrenamiento;
    return Sugerencia(tipo, coincide.group(2)!.trim());
  }
}
