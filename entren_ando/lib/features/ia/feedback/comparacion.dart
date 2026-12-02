import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/base_datos.dart';
import '../../../core/db/fechas.dart';
import '../../../core/db/usuario_actual.dart';

/// Comparación con el periodo anterior (decisión del PO del 30/11, ENT-69).
///
/// La calcula el código con la base local (funciona sin internet), igual que la
/// función `generar-feedback`: periodo de 7 días en Premium o 30 en Gratuito
/// hasta hoy, contra el mismo número de días justo antes.

/// Un ejercicio cuyo peso máximo subió contra el periodo anterior.
class EjercicioQueSubio {
  const EjercicioQueSubio({required this.nombre, required this.antes, required this.ahora});
  final String nombre;
  final double antes;
  final double ahora;
}

class Comparacion {
  const Comparacion({
    required this.semanal,
    required this.completos,
    required this.completosAntes,
    required this.volumenKg,
    required this.volumenAntesKg,
    required this.subieron,
    required this.inicio,
    required this.inicioAntes,
    required this.finAntes,
    this.pesoAntes,
    this.pesoAhora,
    this.pesoDesde,
  });

  /// true = semana (Premium), false = 30 días (Gratuito).
  final bool semanal;
  final int completos;
  final int completosAntes;
  final double volumenKg;
  final double volumenAntesKg;
  final List<EjercicioQueSubio> subieron;

  /// Fechas 'AAAA-MM-DD' del periodo actual (hasta hoy) y del anterior.
  final String inicio;
  final String inicioAntes;
  final String finAntes;

  /// Primera y última medición desde que empieza el periodo anterior (null si hay menos de 2).
  final double? pesoAntes;
  final double? pesoAhora;

  /// Fecha de la primera medición usada ([pesoAntes]).
  final String? pesoDesde;

  /// true si no hay nada que comparar (sin sesiones ni series en los dos periodos).
  bool get vacia => completos == 0 && completosAntes == 0 && volumenKg == 0 && volumenAntesKg == 0;
}

/// Una serie hecha con su fecha, para el cálculo.
typedef SerieComparada = ({String fecha, int idEjercicio, String nombre, double pesoKg, int repeticiones});

/// Cálculo puro (se prueba sin base). Las fechas van como 'AAAA-MM-DD'.
Comparacion calcularComparacion({
  required bool semanal,
  required String hoy,
  required List<({String fecha, String estado})> sesiones,
  required List<SerieComparada> series,
  required List<({String fecha, double pesoKg})> mediciones,
}) {
  final largo = semanal ? 7 : 30;
  final fin = DateTime.parse(hoy);
  final inicio = fin.subtract(Duration(days: largo - 1));
  final inicioAntes = inicio.subtract(Duration(days: largo));
  final i = Fechas.fecha(inicio);
  final ia = Fechas.fecha(inicioAntes);
  bool actual(String f) => f.compareTo(i) >= 0 && f.compareTo(hoy) <= 0;
  bool anterior(String f) => f.compareTo(ia) >= 0 && f.compareTo(i) < 0;

  int completosEn(bool Function(String) en) =>
      sesiones.where((s) => en(s.fecha) && s.estado == 'completa').map((s) => s.fecha).toSet().length;
  double volumenEn(bool Function(String) en) =>
      series.where((s) => en(s.fecha)).fold(0.0, (t, s) => t + s.pesoKg * s.repeticiones);
  Map<int, (String, double)> maximosEn(bool Function(String) en) {
    final m = <int, (String, double)>{};
    for (final s in series.where((s) => en(s.fecha))) {
      final previo = m[s.idEjercicio];
      if (previo == null || s.pesoKg > previo.$2) m[s.idEjercicio] = (s.nombre, s.pesoKg);
    }
    return m;
  }

  final ahora = maximosEn(actual);
  final antes = maximosEn(anterior);
  final subieron = [
    for (final e in ahora.entries)
      if (e.value.$2 > 0 && antes[e.key] != null && antes[e.key]!.$2 < e.value.$2)
        EjercicioQueSubio(nombre: e.value.$1, antes: antes[e.key]!.$2, ahora: e.value.$2),
  ]..sort((a, b) => (b.ahora - b.antes).compareTo(a.ahora - a.antes));

  final pesos = mediciones.where((m) => m.fecha.compareTo(ia) >= 0 && m.pesoKg > 0).toList()
    ..sort((a, b) => a.fecha.compareTo(b.fecha));

  return Comparacion(
    semanal: semanal,
    completos: completosEn(actual),
    completosAntes: completosEn(anterior),
    volumenKg: volumenEn(actual),
    volumenAntesKg: volumenEn(anterior),
    subieron: subieron.take(3).toList(),
    inicio: i,
    inicioAntes: ia,
    finAntes: Fechas.fecha(inicio.subtract(const Duration(days: 1))),
    pesoAntes: pesos.length >= 2 ? pesos.first.pesoKg : null,
    pesoAhora: pesos.length >= 2 ? pesos.last.pesoKg : null,
    pesoDesde: pesos.length >= 2 ? pesos.first.fecha : null,
  );
}

/// Comparación del usuario actual con la base local.
final comparacionProvider = FutureProvider<Comparacion?>((ref) async {
  final idUsuario = ref.watch(usuarioActualIdProvider);
  if (idUsuario == null) return null;
  final bd = await ref.watch(baseDatosProvider.future);
  final hoy = Fechas.hoy();
  final desde = Fechas.fecha(DateTime.parse(hoy).subtract(const Duration(days: 60)));

  final plan = await bd.rawQuery('''
    SELECT p.frecuencia_feedback FROM usuario u JOIN plan p ON p.id_plan = u.id_plan
    WHERE u.id_usuario = ? AND u.eliminado = 0
  ''', [idUsuario]);
  final semanal = plan.isNotEmpty && plan.first['frecuencia_feedback'] == 'semanal';

  final sesiones = await bd.rawQuery('''
    SELECT fecha, estado FROM sesion_entrenamiento
    WHERE id_usuario = ? AND eliminado = 0 AND fecha >= ?
  ''', [idUsuario, desde]);
  final series = await bd.rawQuery('''
    SELECT s.fecha, r.id_ejercicio, COALESCE(ue.nombre_alias, e.nombre_oficial) AS nombre,
           x.peso_kg, x.repeticiones
    FROM sesion_entrenamiento s
    JOIN registro_ejercicio r ON r.id_sesion = s.id_sesion AND r.eliminado = 0
    JOIN serie x ON x.id_registro = r.id_registro AND x.eliminado = 0 AND x.completada_en IS NOT NULL
    JOIN ejercicio e ON e.id_ejercicio = r.id_ejercicio
    LEFT JOIN usuario_ejercicio ue
      ON ue.id_ejercicio = r.id_ejercicio AND ue.id_usuario = ? AND ue.eliminado = 0
    WHERE s.id_usuario = ? AND s.eliminado = 0 AND s.fecha >= ?
  ''', [idUsuario, idUsuario, desde]);
  final mediciones = await bd.rawQuery('''
    SELECT fecha, peso_kg FROM medicion_biometrica
    WHERE id_usuario = ? AND eliminado = 0 AND fecha >= ?
  ''', [idUsuario, desde]);

  return calcularComparacion(
    semanal: semanal,
    hoy: hoy,
    sesiones: [for (final s in sesiones) (fecha: s['fecha'] as String, estado: s['estado'] as String)],
    series: [
      for (final s in series)
        (
          fecha: s['fecha'] as String,
          idEjercicio: s['id_ejercicio'] as int,
          nombre: s['nombre'] as String,
          pesoKg: (s['peso_kg'] as num).toDouble(),
          repeticiones: s['repeticiones'] as int,
        ),
    ],
    mediciones: [
      for (final m in mediciones) (fecha: m['fecha'] as String, pesoKg: (m['peso_kg'] as num).toDouble()),
    ],
  );
});
