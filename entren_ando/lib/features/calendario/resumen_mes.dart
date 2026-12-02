import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/base_datos.dart';
import '../../core/db/fechas.dart';
import '../../core/db/usuario_actual.dart';
import '../../core/diseno.dart';
import 'calendario_repositorio.dart';

/// Resumen de progreso del mes (ENT-71 / ENT-119, RNF-04).
///
/// Días por color, porcentaje de cumplimiento, volumen total (peso ×
/// repeticiones) y los 3 ejercicios con más progreso (la primera sesión del mes
/// contra la última). Usa los colores que ya calculó el calendario y **una sola**
/// consulta de series hechas del mes; todo lo demás se calcula en memoria con
/// [calcularResumen]. Sin internet.

/// Un ejercicio que mejoró en el mes: en kilos o, si es sin peso, en repeticiones.
class ProgresoEjercicio {
  const ProgresoEjercicio({
    required this.nombre,
    required this.primero,
    required this.ultimo,
    required this.enRepeticiones,
  });

  final String nombre;

  /// Mejor marca de la primera sesión del mes (kg o repeticiones).
  final double primero;

  /// Mejor marca de la última sesión del mes (kg o repeticiones).
  final double ultimo;

  /// true para ejercicios sin peso (dominadas, plancha...): se comparan repeticiones.
  final bool enRepeticiones;

  double get diferencia => ultimo - primero;

  /// Mejora relativa, para ordenar juntos kilos y repeticiones.
  double get mejora => primero <= 0 ? diferencia : diferencia / primero;

  String get unidad => enRepeticiones ? 'reps' : 'kg';
}

class ResumenMes {
  const ResumenMes({
    required this.conteo,
    required this.porcentaje,
    required this.volumenKg,
    required this.top,
  });

  /// Días por color (los mismos de la leyenda del calendario).
  final Map<EstadoDia, int> conteo;

  /// Cumplimiento de 0 a 100. null si en el mes todavía no tocaba entrenar.
  final int? porcentaje;

  /// Suma de peso × repeticiones de todas las series hechas del mes.
  final double volumenKg;

  /// Hasta 3 ejercicios con más progreso, de mayor a menor.
  final List<ProgresoEjercicio> top;
}

/// Una serie hecha del mes, en orden de fecha ('AAAA-MM-DD') y número de serie.
typedef SerieDelMes = ({String fecha, int idEjercicio, String nombre, double pesoKg, int repeticiones});

/// Calcula el resumen (función pura, se prueba sin base).
///
/// * Cumplimiento = (completos + ½ parciales) ÷ días que tocaba entrenar
///   (completos + parciales + grises). Los descansos no cuentan, y hoy tampoco
///   mientras siga sin registro (en el calendario va como "hoy", no como gris);
///   en cuanto queda completo o parcial, ya cuenta.
/// * Progreso por ejercicio = el peso más alto de su última sesión del mes contra
///   el más alto de la primera. Sin peso (0 kg), lo mismo con las repeticiones.
///   Hacen falta al menos 2 sesiones y solo cuentan los que mejoraron.
ResumenMes calcularResumen({
  required Map<EstadoDia, int> conteo,
  required List<SerieDelMes> series,
}) {
  final completos = conteo[EstadoDia.completo] ?? 0;
  final parciales = conteo[EstadoDia.parcial] ?? 0;
  final grises = conteo[EstadoDia.sinActividad] ?? 0;
  final tocaba = completos + parciales + grises;
  final porcentaje = tocaba == 0 ? null : ((completos + parciales * 0.5) / tocaba * 100).round();

  // Volumen y, por ejercicio y por fecha, el mejor peso y las mejores repeticiones.
  var volumen = 0.0;
  final nombres = <int, String>{};
  final mejores = <int, Map<String, ({double peso, int reps})>>{};
  for (final s in series) {
    volumen += s.pesoKg * s.repeticiones;
    nombres[s.idEjercicio] = s.nombre;
    final porFecha = mejores.putIfAbsent(s.idEjercicio, () => {});
    final actual = porFecha[s.fecha];
    porFecha[s.fecha] = (
      peso: actual == null || s.pesoKg > actual.peso ? s.pesoKg : actual.peso,
      reps: actual == null || s.repeticiones > actual.reps ? s.repeticiones : actual.reps,
    );
  }

  final progresos = <ProgresoEjercicio>[];
  mejores.forEach((id, porFecha) {
    if (porFecha.length < 2) return;
    final fechas = porFecha.keys.toList()..sort();
    final primera = porFecha[fechas.first]!;
    final ultima = porFecha[fechas.last]!;
    final sinPeso = primera.peso <= 0 && ultima.peso <= 0;
    final progreso = ProgresoEjercicio(
      nombre: nombres[id]!,
      primero: sinPeso ? primera.reps.toDouble() : primera.peso,
      ultimo: sinPeso ? ultima.reps.toDouble() : ultima.peso,
      enRepeticiones: sinPeso,
    );
    if (progreso.diferencia > 0) progresos.add(progreso);
  });
  progresos.sort((a, b) => b.mejora.compareTo(a.mejora));

  return ResumenMes(
    conteo: conteo,
    porcentaje: porcentaje,
    volumenKg: volumen,
    top: progresos.take(3).toList(),
  );
}

/// Series **hechas** del mes (`completada_en` no nula), igual que la función
/// `generar-feedback` (ENT-68), para que el resumen y el feedback den lo mismo.
/// Argumentos: id_usuario (alias), id_usuario, primer día, último día.
const String consultaSeriesDelMes = '''
  SELECT s.fecha, r.id_ejercicio,
         COALESCE(ue.nombre_alias, e.nombre_oficial) AS nombre,
         x.peso_kg, x.repeticiones
  FROM sesion_entrenamiento s
  JOIN registro_ejercicio r ON r.id_sesion = s.id_sesion AND r.eliminado = 0
  JOIN serie x ON x.id_registro = r.id_registro AND x.eliminado = 0
              AND x.completada_en IS NOT NULL
  JOIN ejercicio e ON e.id_ejercicio = r.id_ejercicio
  LEFT JOIN usuario_ejercicio ue
    ON ue.id_ejercicio = r.id_ejercicio AND ue.id_usuario = ? AND ue.eliminado = 0
  WHERE s.id_usuario = ? AND s.fecha BETWEEN ? AND ? AND s.eliminado = 0
  ORDER BY s.fecha, r.orden, x.numero_serie
''';

/// Resumen del mes visible (ENT-71). La llave es el 1.er día del mes.
final resumenMesProvider = FutureProvider.family<ResumenMes?, DateTime>((ref, primerDia) async {
  final idUsuario = ref.watch(usuarioActualIdProvider);
  if (idUsuario == null) return null;
  final mes = await ref.watch(mesCalendarioProvider(primerDia).future);
  if (mes == null) return null;
  final bd = await ref.watch(baseDatosProvider.future);
  final ultimoDia = DateTime.utc(primerDia.year, primerDia.month + 1, 0);

  final filas = await bd.rawQuery(
    consultaSeriesDelMes,
    [idUsuario, idUsuario, Fechas.fecha(primerDia), Fechas.fecha(ultimoDia)],
  );

  return calcularResumen(
    conteo: mes.conteo,
    series: [
      for (final f in filas)
        (
          fecha: f['fecha'] as String,
          idEjercicio: f['id_ejercicio'] as int,
          nombre: f['nombre'] as String,
          pesoKg: (f['peso_kg'] as num).toDouble(),
          repeticiones: f['repeticiones'] as int,
        ),
    ],
  );
});
