import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/base_datos.dart';
import '../../../core/db/fechas.dart';
import '../../../core/db/usuario_actual.dart';

/// ¿Tu comida alcanza? (ENT-131).
///
/// Compara lo que comes en promedio al día contra lo que necesitas para tu
/// objetivo. Lo calcula el código con la base local (funciona sin internet),
/// con la misma fórmula que `estimarNecesidades` de la función
/// `generar-feedback`: Mifflin-St Jeor con un factor por días de entrenamiento,
/// ajustada por objetivo, y proteína de 1.6 a 2.2 g por kg. Es una referencia,
/// no una dieta.

enum Nivel { falta, bien, sobra }

class Necesidades {
  const Necesidades({required this.calorias, required this.proteinaMin, required this.proteinaMax});
  final int calorias;
  final int proteinaMin;
  final int proteinaMax;
}

class ComidaAlcanza {
  const ComidaAlcanza({
    required this.semanal,
    required this.diasConRegistro,
    this.caloriasDia,
    this.proteinaDia,
    this.necesidades,
    this.objetivo,
    this.falta,
  });

  final bool semanal;
  final int diasConRegistro;
  final int? caloriasDia;
  final int? proteinaDia;
  final Necesidades? necesidades;
  final String? objetivo;

  /// Qué falta para calcular ("Registra tu peso y estatura…"); null si se pudo.
  final String? falta;

  /// Fuera de ±10 % de las calorías estimadas cuenta como falta o sobra.
  Nivel? get calorias {
    final n = necesidades, c = caloriasDia;
    if (n == null || c == null) return null;
    if (c < n.calorias * 0.9) return Nivel.falta;
    if (c > n.calorias * 1.1) return Nivel.sobra;
    return Nivel.bien;
  }

  Nivel? get proteina {
    final n = necesidades, p = proteinaDia;
    if (n == null || p == null) return null;
    if (p < n.proteinaMin) return Nivel.falta;
    if (p > n.proteinaMax) return Nivel.sobra;
    return Nivel.bien;
  }

  /// "para ganar músculo", "para bajar grasa"...
  String get paraObjetivo => switch (objetivo) {
        'hipertrofia' => 'para ganar músculo',
        'perdida_grasa' => 'para bajar grasa',
        'fuerza' => 'para ganar fuerza',
        'resistencia' => 'para tu resistencia',
        _ => 'para tu objetivo',
      };
}

/// Igual que `estimarNecesidades` del servidor. Sin peso o estatura, null.
Necesidades? estimarNecesidades({
  double? pesoKg,
  double? estaturaCm,
  int? edad,
  String? sexo,
  required int diasPorSemana,
  String? objetivo,
}) {
  if (pesoKg == null || pesoKg <= 0 || estaturaCm == null || estaturaCm <= 0) return null;
  final e = (edad != null && edad > 0) ? edad : 25;
  final ajusteSexo = sexo == 'masculino' ? 5 : sexo == 'femenino' ? -161 : -78;
  final basal = 10 * pesoKg + 6.25 * estaturaCm - 5 * e + ajusteSexo;
  final actividad = diasPorSemana <= 2 ? 1.375 : diasPorSemana <= 4 ? 1.55 : 1.725;
  final factor = objetivo == 'perdida_grasa' ? 0.85 : objetivo == 'hipertrofia' ? 1.1 : 1.0;
  return Necesidades(
    calorias: ((basal * actividad * factor) / 10).round() * 10,
    proteinaMin: (pesoKg * 1.6).round(),
    proteinaMax: (pesoKg * 2.2).round(),
  );
}

/// Edad en años cumplidos a [hoy] desde 'AAAA-MM-DD'.
int? edadEn(String? fechaNacimiento, String hoy) {
  if (fechaNacimiento == null || fechaNacimiento.length < 10) return null;
  final n = DateTime.parse(fechaNacimiento.substring(0, 10));
  final h = DateTime.parse(hoy);
  return h.year - n.year - ((h.month < n.month || (h.month == n.month && h.day < n.day)) ? 1 : 0);
}

/// Cálculo puro (se prueba sin base). Promedia solo los días con comidas.
ComidaAlcanza calcularComidaAlcanza({
  required bool semanal,
  required List<({String fecha, int calorias, double? proteinas})> comidas,
  double? pesoKg,
  double? estaturaCm,
  int? edad,
  String? sexo,
  required int diasPorSemana,
  String? objetivo,
}) {
  final porDia = <String, (int, double)>{};
  for (final c in comidas) {
    final previo = porDia[c.fecha] ?? (0, 0.0);
    porDia[c.fecha] = (previo.$1 + c.calorias, previo.$2 + (c.proteinas ?? 0));
  }
  final dias = porDia.length;
  final necesidades = estimarNecesidades(
    pesoKg: pesoKg,
    estaturaCm: estaturaCm,
    edad: edad,
    sexo: sexo,
    diasPorSemana: diasPorSemana,
    objetivo: objetivo,
  );
  String? falta;
  if (necesidades == null) {
    falta = 'Registra tu peso y estatura en Perfil para saber cuánto necesitas.';
  } else if (dias == 0) {
    falta = 'Registra tus comidas en la pestaña Comidas para compararlas con lo que necesitas.';
  }
  return ComidaAlcanza(
    semanal: semanal,
    diasConRegistro: dias,
    caloriasDia: dias == 0 ? null : (porDia.values.fold(0, (t, d) => t + d.$1) / dias).round(),
    proteinaDia: dias == 0 ? null : (porDia.values.fold(0.0, (t, d) => t + d.$2) / dias).round(),
    necesidades: necesidades,
    objetivo: objetivo,
    falta: falta,
  );
}

/// Del usuario actual, con la base local. Mismo periodo que la comparación:
/// 7 días en Premium y 30 en Gratuito, hasta hoy.
final comidaAlcanzaProvider = FutureProvider<ComidaAlcanza?>((ref) async {
  final idUsuario = ref.watch(usuarioActualIdProvider);
  if (idUsuario == null) return null;
  final bd = await ref.watch(baseDatosProvider.future);
  final hoy = Fechas.hoy();

  final usuario = await bd.rawQuery('''
    SELECT u.sexo, u.fecha_nacimiento, p.frecuencia_feedback
    FROM usuario u JOIN plan p ON p.id_plan = u.id_plan
    WHERE u.id_usuario = ? AND u.eliminado = 0
  ''', [idUsuario]);
  if (usuario.isEmpty) return null;
  final semanal = usuario.first['frecuencia_feedback'] == 'semanal';
  final desde = Fechas.fecha(DateTime.parse(hoy).subtract(Duration(days: semanal ? 6 : 29)));

  final perfil = await bd.rawQuery('''
    SELECT objetivo, dias_por_semana FROM perfil_entrenamiento
    WHERE id_usuario = ? AND eliminado = 0
    ORDER BY actualizado_en DESC LIMIT 1
  ''', [idUsuario]);
  // Días de entrenamiento: los del ciclo activo; si no hay, los del perfil.
  final ciclo = await bd.rawQuery('''
    SELECT COUNT(*) AS n FROM ciclo_rutina c
    JOIN dia_rutina d ON d.id_ciclo = c.id_ciclo AND d.eliminado = 0 AND d.es_descanso = 0
    WHERE c.id_usuario = ? AND c.estado = 'activo' AND c.eliminado = 0
  ''', [idUsuario]);
  final medicion = await bd.rawQuery('''
    SELECT peso_kg, estatura_cm FROM medicion_biometrica
    WHERE id_usuario = ? AND eliminado = 0
    ORDER BY fecha DESC, actualizado_en DESC LIMIT 1
  ''', [idUsuario]);
  // fecha_hora es ISO con hora de Ciudad de México: los 10 primeros son la fecha.
  final comidas = await bd.rawQuery('''
    SELECT substr(fecha_hora, 1, 10) AS fecha, calorias, proteinas_g FROM registro_comida
    WHERE id_usuario = ? AND eliminado = 0 AND substr(fecha_hora, 1, 10) BETWEEN ? AND ?
  ''', [idUsuario, desde, hoy]);

  final diasCiclo = ciclo.first['n'] as int;
  final diasPerfil = perfil.isEmpty ? null : perfil.first['dias_por_semana'] as int?;
  return calcularComidaAlcanza(
    semanal: semanal,
    comidas: [
      for (final c in comidas)
        (
          fecha: c['fecha'] as String,
          calorias: c['calorias'] as int,
          proteinas: (c['proteinas_g'] as num?)?.toDouble(),
        ),
    ],
    pesoKg: medicion.isEmpty ? null : (medicion.first['peso_kg'] as num).toDouble(),
    estaturaCm: medicion.isEmpty ? null : (medicion.first['estatura_cm'] as num?)?.toDouble(),
    edad: edadEn(usuario.first['fecha_nacimiento'] as String?, hoy),
    sexo: usuario.first['sexo'] as String?,
    diasPorSemana: diasCiclo > 0 ? diasCiclo : (diasPerfil ?? 3),
    objetivo: perfil.isEmpty ? null : perfil.first['objetivo'] as String?,
  );
});
