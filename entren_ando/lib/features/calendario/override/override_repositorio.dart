import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../../core/db/base_datos.dart';
import '../../../core/db/escritura_local.dart';
import '../../../core/db/fechas.dart';
import '../../../core/db/usuario_actual.dart';
import 'antiguedad.dart';

/// Override de días pasados (ENT-70 / ENT-118, RF-09, RF-10, CU-07).
///
/// * "Forzar a completado" un día gris: crea la sesión con `es_override = 1` y
///   estado 'completa', copia ejercicios y series de la última sesión del mismo
///   día de la rutina y completa con los objetivos lo que falte (o usa solo los
///   objetivos si no hay sesión previa).
/// * Cambiar entre Completo y Parcial un día verde o naranja: actualiza el
///   `estado` de esa misma sesión con `es_override = 1`, sin borrar series.
///
/// Solo días pasados de los últimos 30 ([puedeOverride]); todo en una
/// transacción y en la base local, así que funciona sin internet.

/// true si [fecha] ('AAAA-MM-DD') admite override: ya pasó (al menos 1 día)
/// y tiene 30 días o menos. Hoy no: hoy se registra en la bitácora.
/// No cambia [sePuedeEditar], que la bitácora usa para hoy.
bool puedeOverride(String fecha, {DateTime? hoy}) {
  return diasDeAntiguedad(fecha, hoy: hoy) >= 1 && sePuedeEditar(fecha, hoy: hoy);
}

/// Series de un ejercicio forzado: las copiadas y, si son menos que el objetivo,
/// las que faltan con los objetivos de la rutina. Todas llevan `completada_en`
/// para que el feedback de la IA (ENT-68) y el resumen (ENT-71) las cuenten.
/// Función pura para probarla sin base.
List<Map<String, Object?>> seriesCompletas({
  required List<({num pesoKg, int repeticiones})> copiadas,
  required int seriesObjetivo,
  required int repsObjetivo,
  required num? pesoObjetivoKg,
  required String completadaEn,
}) {
  final total = copiadas.length > seriesObjetivo ? copiadas.length : seriesObjetivo;
  return [
    for (var i = 0; i < total; i++)
      {
        'numero_serie': i + 1,
        'peso_kg': i < copiadas.length ? copiadas[i].pesoKg : (pesoObjetivoKg ?? 0),
        'repeticiones': i < copiadas.length ? copiadas[i].repeticiones : repsObjetivo,
        'completada_en': completadaEn,
      },
  ];
}

class OverrideRepositorio {
  OverrideRepositorio(this._bd, this._idUsuario);

  final Database _bd;
  final String _idUsuario;

  /// Día de la rutina que tocaba en una fecha: ciclo activo que ya había
  /// empezado (y no había terminado) y día de la semana que no es descanso.
  /// Argumentos: id_usuario, fecha, fecha, dia_semana.
  static const String consultaDiaDeRutina = '''
    SELECT d.id_dia
    FROM dia_rutina d
    JOIN ciclo_rutina c ON c.id_ciclo = d.id_ciclo
    WHERE c.id_usuario = ? AND c.estado = 'activo' AND c.eliminado = 0
      AND c.fecha_inicio <= ? AND (c.fecha_fin IS NULL OR c.fecha_fin >= ?)
      AND d.eliminado = 0 AND d.dia_semana = ? AND d.es_descanso = 0
    ORDER BY c.fecha_inicio DESC
    LIMIT 1
  ''';

  /// Marca [fecha] como completada (día gris de los últimos 30 días).
  ///
  /// Lanza [StateError] con un mensaje para mostrar si no se puede.
  Future<void> forzarCompletado(String fecha) async {
    if (!puedeOverride(fecha)) {
      throw StateError('Solo se pueden marcar días pasados de los últimos $diasEditables días.');
    }

    await _bd.transaction((txn) async {
      final escritura = EscrituraLocal(txn);

      final existentes = await txn.rawQuery('''
        SELECT 1 FROM sesion_entrenamiento
        WHERE id_usuario = ? AND fecha = ? AND eliminado = 0
        LIMIT 1
      ''', [_idUsuario, fecha]);
      if (existentes.isNotEmpty) throw StateError('Ese día ya tiene un registro.');

      final diaSemana = Fechas.deTexto(fecha).weekday;
      final dias = await txn.rawQuery(consultaDiaDeRutina, [_idUsuario, fecha, fecha, diaSemana]);
      if (dias.isEmpty) {
        throw StateError('Ese día no tenía entrenamiento en tu rutina o el ciclo aún no empezaba.');
      }
      final idDia = dias.first['id_dia'] as String;

      final idSesion = (await escritura.insertar('sesion_entrenamiento', {
        'id_usuario': _idUsuario,
        'id_dia': idDia,
        'fecha': fecha,
        'estado': 'completa',
        'es_override': 1,
      }))!;

      // La última sesión del mismo día de la rutina (antes de esa fecha) con ejercicios.
      final ultimas = await txn.rawQuery('''
        SELECT s.id_sesion
        FROM sesion_entrenamiento s
        WHERE s.id_usuario = ? AND s.id_dia = ? AND s.fecha < ? AND s.eliminado = 0
          AND EXISTS (SELECT 1 FROM registro_ejercicio r
                      WHERE r.id_sesion = s.id_sesion AND r.eliminado = 0)
        ORDER BY s.fecha DESC
        LIMIT 1
      ''', [_idUsuario, idDia, fecha]);
      final idOrigen = ultimas.isEmpty ? null : ultimas.first['id_sesion'] as String;

      await _llenarSesion(txn, escritura, idDia: idDia, origen: idOrigen, destino: idSesion);
    });
  }

  /// Cambia un día verde o naranja a 'completa' o 'parcial' (criterio 5).
  /// Actualiza esa misma sesión con `es_override = 1`; no toca las series.
  Future<void> cambiarEstado(String fecha, String estado) async {
    if (estado != 'completa' && estado != 'parcial') {
      throw ArgumentError('Estado no válido: $estado');
    }
    if (!puedeOverride(fecha)) {
      throw StateError('Solo se pueden cambiar días pasados de los últimos $diasEditables días.');
    }
    final cambiadas = await EscrituraLocal(_bd).actualizar(
      'sesion_entrenamiento',
      {'estado': estado, 'es_override': 1},
      where: "id_usuario = ? AND fecha = ? AND eliminado = 0 AND estado IN ('completa', 'parcial')",
      whereArgs: [_idUsuario, fecha],
    );
    if (cambiadas == 0) throw StateError('Ese día no tiene un entrenamiento registrado.');
  }

  /// Un registro por ejercicio de la plantilla del día, todos completados. Copia
  /// el ejercicio (también si fue una sustitución) y sus series de [origen] y
  /// completa con los objetivos lo que falte, así ningún ejercicio queda a medias.
  Future<void> _llenarSesion(
    Transaction txn,
    EscrituraLocal escritura, {
    required String idDia,
    required String? origen,
    required String destino,
  }) async {
    final programados = await txn.rawQuery('''
      SELECT id_programado, id_ejercicio, orden, series_objetivo, reps_objetivo, peso_objetivo_kg
      FROM ejercicio_programado
      WHERE id_dia = ? AND eliminado = 0
      ORDER BY orden
    ''', [idDia]);
    final ahora = Fechas.ahoraIso();

    for (final p in programados) {
      // Lo que se hizo de este ejercicio la última vez (si hubo).
      Map<String, Object?>? previo;
      var copiadas = <({num pesoKg, int repeticiones})>[];
      if (origen != null) {
        final registros = await txn.rawQuery('''
          SELECT id_registro, id_ejercicio, es_sustitucion
          FROM registro_ejercicio
          WHERE id_sesion = ? AND id_programado = ? AND eliminado = 0
          ORDER BY creado_en
          LIMIT 1
        ''', [origen, p['id_programado']]);
        if (registros.isNotEmpty) {
          previo = registros.first;
          final series = await txn.rawQuery('''
            SELECT peso_kg, repeticiones
            FROM serie
            WHERE id_registro = ? AND eliminado = 0
            ORDER BY numero_serie
          ''', [previo['id_registro']]);
          copiadas = [
            for (final s in series)
              (pesoKg: s['peso_kg'] as num, repeticiones: s['repeticiones'] as int),
          ];
        }
      }

      final idRegistro = (await escritura.insertar('registro_ejercicio', {
        'id_sesion': destino,
        'id_programado': p['id_programado'],
        'id_ejercicio': previo?['id_ejercicio'] ?? p['id_ejercicio'],
        'es_sustitucion': previo?['es_sustitucion'] ?? 0,
        'orden': p['orden'],
        'completado': 1,
      }))!;

      final filas = seriesCompletas(
        copiadas: copiadas,
        seriesObjetivo: p['series_objetivo'] as int,
        repsObjetivo: p['reps_objetivo'] as int,
        pesoObjetivoKg: p['peso_objetivo_kg'] as num?,
        completadaEn: ahora,
      );
      for (final fila in filas) {
        await escritura.insertar('serie', {'id_registro': idRegistro, ...fila});
      }
    }
  }
}

/// Repositorio del override para el usuario actual (null si no hay usuario).
final overrideRepositorioProvider = FutureProvider<OverrideRepositorio?>((ref) async {
  final idUsuario = ref.watch(usuarioActualIdProvider);
  if (idUsuario == null) return null;
  final bd = await ref.watch(baseDatosProvider.future);
  return OverrideRepositorio(bd, idUsuario);
});
