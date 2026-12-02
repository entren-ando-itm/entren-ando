import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../core/db/base_datos.dart';
import '../../core/db/escritura_local.dart';
import '../../core/db/fechas.dart';
import '../../core/db/usuario_actual.dart';

/// Objetivos permitidos por el CHECK de perfil_entrenamiento, con su texto.
const Map<String, String> objetivosPerfil = {
  'fuerza': 'Fuerza',
  'hipertrofia': 'Hipertrofia',
  'perdida_grasa': 'Pérdida de grasa',
  'resistencia': 'Resistencia',
  'salud': 'Salud',
};

/// Niveles permitidos por el CHECK de perfil_entrenamiento, con su texto.
const Map<String, String> nivelesPerfil = {
  'principiante': 'Principiante',
  'intermedio': 'Intermedio',
  'avanzado': 'Avanzado',
};

/// Duraciones de la sesión que se ofrecen (ENT-126), en minutos, con su texto.
/// La columna acepta de 15 a 240 o NULL (CHECK); "90 o más" se guarda como 90.
/// [sinLimite] (0) es solo para elegir en pantalla: se guarda como NULL y la IA
/// arma la sesión completa normal (decisión del PO del 2 de diciembre).
const int sinLimite = 0;
const Map<int, String> duracionesSesion = {
  30: '30 minutos',
  45: '45 minutos',
  60: '60 minutos',
  90: '90 minutos o más',
  sinLimite: 'Sin límite (sesión completa)',
};

/// Convierte la opción elegida en el valor de la columna (NULL = sin límite).
int? minutosDeOpcion(int opcion) => opcion == sinLimite ? null : opcion;

/// Sexo como lo acepta el CHECK de `usuario.sexo`, con su texto.
const Map<String, String> sexosUsuario = {
  'femenino': 'Mujer',
  'masculino': 'Hombre',
  'otro': 'Otro',
};

/// Datos de perfil_entrenamiento del usuario.
class PerfilEntrenamiento {
  const PerfilEntrenamiento({
    required this.objetivo,
    required this.nivel,
    required this.diasPorSemana,
    this.notasLesiones,
    this.minutosPorSesion,
  });

  final String objetivo;
  final String nivel;
  final int diasPorSemana;
  final String? notasLesiones;

  /// Duración de la sesión en minutos (ENT-126). null = sin límite (sesión completa).
  final int? minutosPorSesion;
}

/// Dónde entrena el usuario (Primeros pasos, ENT-126).
enum DondeEntrena {
  /// Todo el equipo del catálogo.
  gimnasio,

  /// Peso corporal y el equipo que elija.
  casa,

  /// Todo el equipo (gimnasio y casa).
  ambos,
}

/// Respuestas de Primeros pasos (ENT-126). Las opcionales pueden ir en null.
class RespuestasPrimerosPasos {
  const RespuestasPrimerosPasos({
    required this.objetivo,
    required this.nivel,
    required this.diasPorSemana,
    required this.dondeEntrena,
    required this.pesoKg,
    required this.estaturaCm,
    required this.minutosPorSesion,
    this.equipoCasa = const {},
    this.porcentajeGrasa,
    this.notasLesiones,
    this.fechaNacimiento,
    this.sexo,
  });

  final String objetivo;
  final String nivel;
  final int diasPorSemana;
  final DondeEntrena dondeEntrena;

  /// Equipo que tiene en casa (solo cuenta si [dondeEntrena] es casa).
  final Set<int> equipoCasa;
  final double pesoKg;
  final double estaturaCm;

  /// null = sin límite (sesión completa).
  final int? minutosPorSesion;
  final double? porcentajeGrasa;
  final String? notasLesiones;

  /// 'AAAA-MM-DD'.
  final String? fechaNacimiento;

  /// 'femenino', 'masculino' u 'otro'.
  final String? sexo;

  /// El equipo que se guarda en usuario_equipo según dónde entrena.
  Set<int> equipoAGuardar(Iterable<int> todoElEquipo) =>
      dondeEntrena == DondeEntrena.casa ? equipoCasa : todoElEquipo.toSet();
}

/// Una fila de medicion_biometrica.
class Medicion {
  const Medicion({
    required this.idMedicion,
    required this.fecha,
    required this.pesoKg,
    required this.estaturaCm,
    this.porcentajeGrasa,
  });

  final String idMedicion;
  final String fecha;
  final double pesoKg;
  final double estaturaCm;
  final double? porcentajeGrasa;
}

/// Un equipo del catálogo y si el usuario lo tiene.
class EquipoUsuario {
  const EquipoUsuario({
    required this.idEquipo,
    required this.nombre,
    required this.loTiene,
    this.categoria,
  });

  final int idEquipo;
  final String nombre;
  final String? categoria;
  final bool loTiene;
}

/// Validaciones del perfil: son las mismas reglas que los CHECK del esquema.
/// Devuelven el texto del error o null si el valor está bien.
abstract final class ValidarPerfil {
  /// Convierte "72,5" o "72.5" en número.
  static double? numero(String? texto) =>
      double.tryParse((texto ?? '').trim().replaceAll(',', '.'));

  static String? objetivo(String? valor) =>
      objetivosPerfil.containsKey(valor) ? null : 'Elige tu objetivo.';

  static String? nivel(String? valor) =>
      nivelesPerfil.containsKey(valor) ? null : 'Elige tu nivel.';

  /// CHECK (dias_por_semana BETWEEN 1 AND 7).
  static String? diasPorSemana(String? texto) {
    final dias = int.tryParse((texto ?? '').trim());
    if (dias == null) return 'Escribe un número de días.';
    if (dias < 1 || dias > 7) return 'Elige de 1 a 7 días.';
    return null;
  }

  /// CHECK (peso_kg > 0).
  static String? pesoKg(String? texto) {
    final peso = numero(texto);
    if (peso == null) return 'Escribe tu peso en kg.';
    if (peso <= 0) return 'El peso debe ser mayor que 0.';
    return null;
  }

  /// CHECK (estatura_cm > 0).
  static String? estaturaCm(String? texto) {
    final estatura = numero(texto);
    if (estatura == null) return 'Escribe tu estatura en cm.';
    if (estatura <= 0) return 'La estatura debe ser mayor que 0.';
    return null;
  }

  /// CHECK (minutos_por_sesion IS NULL OR minutos_por_sesion BETWEEN 15 AND 240).
  /// null es válido: sin límite (sesión completa).
  static String? minutosPorSesion(int? minutos) =>
      (minutos != null && (minutos < 15 || minutos > 240)) ? 'Elige cuánto dura tu sesión.' : null;

  /// CHECK (sexo IS NULL OR sexo IN (...)).
  static String? sexo(String? valor) =>
      (valor == null || sexosUsuario.containsKey(valor)) ? null : 'Elige una opción.';

  /// La grasa es opcional; si la escribes, es un porcentaje mayor que 0 y menor que 100.
  static String? porcentajeGrasa(String? texto) {
    if ((texto ?? '').trim().isEmpty) return null;
    final grasa = numero(texto);
    if (grasa == null) return 'Escribe un porcentaje o déjalo vacío.';
    if (grasa <= 0 || grasa >= 100) return 'Debe ser mayor que 0 y menor que 100.';
    return null;
  }
}

/// Lee y guarda el perfil, las mediciones y el equipo del usuario (ENT-18).
///
/// Son datos de salud: solo van a la base local cifrada. No los guardes en
/// SharedPreferences ni los imprimas en logs.
class PerfilRepositorio {
  PerfilRepositorio(this._bd, this._idUsuario);

  final DatabaseExecutor _bd;
  final String _idUsuario;

  Future<PerfilEntrenamiento?> perfil() async {
    final filas = await _bd.rawQuery('''
      SELECT objetivo, nivel_experiencia, dias_por_semana, notas_lesiones, minutos_por_sesion
      FROM perfil_entrenamiento
      WHERE id_usuario = ? AND eliminado = 0
    ''', [_idUsuario]);
    if (filas.isEmpty) return null;
    final f = filas.first;
    return PerfilEntrenamiento(
      objetivo: f['objetivo'] as String,
      nivel: f['nivel_experiencia'] as String,
      diasPorSemana: f['dias_por_semana'] as int,
      notasLesiones: f['notas_lesiones'] as String?,
      minutosPorSesion: f['minutos_por_sesion'] as int?,
    );
  }

  /// true si el usuario todavía no hace Primeros pasos (no tiene perfil).
  Future<bool> necesitaPrimerosPasos() async => await perfil() == null;

  /// Guarda Primeros pasos (ENT-126) en UNA transacción: perfil, medición de
  /// hoy, equipo y, si los dio, fecha de nacimiento y sexo. Sin internet; el
  /// motor de sincronización lo sube después.
  Future<void> guardarPrimerosPasos(RespuestasPrimerosPasos r) async {
    final error = ValidarPerfil.minutosPorSesion(r.minutosPorSesion) ?? ValidarPerfil.sexo(r.sexo);
    if (error != null) throw ArgumentError(error);
    final bd = _bd;
    if (bd is! Database) throw StateError('guardarPrimerosPasos necesita la base, no una transacción.');
    await bd.transaction((txn) async {
      final enTxn = PerfilRepositorio(txn, _idUsuario);
      await enTxn.guardarPerfil(PerfilEntrenamiento(
        objetivo: r.objetivo,
        nivel: r.nivel,
        diasPorSemana: r.diasPorSemana,
        notasLesiones: r.notasLesiones,
        minutosPorSesion: r.minutosPorSesion,
      ));
      await enTxn.agregarMedicion(
        pesoKg: r.pesoKg,
        estaturaCm: r.estaturaCm,
        porcentajeGrasa: r.porcentajeGrasa,
      );
      final todo = await enTxn.equipo();
      final quiero = r.equipoAGuardar(todo.map((e) => e.idEquipo));
      for (final e in todo) {
        if (e.loTiene != quiero.contains(e.idEquipo)) {
          await enTxn.cambiarEquipo(e.idEquipo, loTiene: quiero.contains(e.idEquipo));
        }
      }
      final datosUsuario = <String, Object?>{
        if (r.fechaNacimiento != null) 'fecha_nacimiento': r.fechaNacimiento,
        if (r.sexo != null) 'sexo': r.sexo,
      };
      if (datosUsuario.isNotEmpty) {
        await EscrituraLocal(txn).actualizar(
          'usuario',
          datosUsuario,
          where: 'id_usuario = ? AND eliminado = 0',
          whereArgs: [_idUsuario],
        );
      }
    });
  }

  /// Guarda el perfil (1 a 1 con el usuario): lo actualiza si existe o lo crea.
  Future<void> guardarPerfil(PerfilEntrenamiento perfil) async {
    final error = ValidarPerfil.objetivo(perfil.objetivo) ??
        ValidarPerfil.nivel(perfil.nivel) ??
        ValidarPerfil.diasPorSemana('${perfil.diasPorSemana}') ??
        ValidarPerfil.minutosPorSesion(perfil.minutosPorSesion);
    if (error != null) throw ArgumentError(error);

    final notas = perfil.notasLesiones?.trim();
    final valores = {
      'objetivo': perfil.objetivo,
      'nivel_experiencia': perfil.nivel,
      'dias_por_semana': perfil.diasPorSemana,
      'notas_lesiones': (notas == null || notas.isEmpty) ? null : notas,
      'minutos_por_sesion': perfil.minutosPorSesion,
    };
    final escritura = EscrituraLocal(_bd);
    final cambiadas = await escritura.actualizar(
      'perfil_entrenamiento',
      valores,
      where: 'id_usuario = ? AND eliminado = 0',
      whereArgs: [_idUsuario],
    );
    if (cambiadas == 0) {
      await escritura.insertar('perfil_entrenamiento', {'id_usuario': _idUsuario, ...valores});
    }
  }

  /// Historial de mediciones, de la más nueva a la más vieja.
  Future<List<Medicion>> mediciones() async {
    final filas = await _bd.rawQuery('''
      SELECT id_medicion, fecha, peso_kg, estatura_cm, porcentaje_grasa
      FROM medicion_biometrica
      WHERE id_usuario = ? AND eliminado = 0
      ORDER BY fecha DESC, creado_en DESC
    ''', [_idUsuario]);
    return filas
        .map((f) => Medicion(
              idMedicion: f['id_medicion'] as String,
              fecha: f['fecha'] as String,
              pesoKg: (f['peso_kg'] as num).toDouble(),
              estaturaCm: (f['estatura_cm'] as num).toDouble(),
              porcentajeGrasa: (f['porcentaje_grasa'] as num?)?.toDouble(),
            ))
        .toList();
  }

  /// Agrega una medición con la fecha de hoy.
  Future<void> agregarMedicion({
    required double pesoKg,
    required double estaturaCm,
    double? porcentajeGrasa,
  }) async {
    final error = ValidarPerfil.pesoKg('$pesoKg') ??
        ValidarPerfil.estaturaCm('$estaturaCm') ??
        (porcentajeGrasa == null ? null : ValidarPerfil.porcentajeGrasa('$porcentajeGrasa'));
    if (error != null) throw ArgumentError(error);

    await EscrituraLocal(_bd).insertar('medicion_biometrica', {
      'id_usuario': _idUsuario,
      'fecha': Fechas.hoy(),
      'peso_kg': pesoKg,
      'estatura_cm': estaturaCm,
      'porcentaje_grasa': porcentajeGrasa,
    });
  }

  /// Todo el equipo del catálogo, marcando el que tiene el usuario.
  Future<List<EquipoUsuario>> equipo() async {
    final filas = await _bd.rawQuery('''
      SELECT eq.id_equipo, eq.nombre, eq.categoria,
             CASE WHEN ue.id_equipo IS NULL THEN 0 ELSE 1 END AS lo_tiene
      FROM equipo eq
      LEFT JOIN usuario_equipo ue
        ON ue.id_equipo = eq.id_equipo AND ue.id_usuario = ? AND ue.eliminado = 0
      ORDER BY eq.categoria COLLATE NOCASE, eq.nombre COLLATE NOCASE
    ''', [_idUsuario]);
    return filas
        .map((f) => EquipoUsuario(
              idEquipo: f['id_equipo'] as int,
              nombre: f['nombre'] as String,
              categoria: f['categoria'] as String?,
              loTiene: f['lo_tiene'] == 1,
            ))
        .toList();
  }

  /// Marca o desmarca un equipo. Desmarcar es eliminado = 1, nunca DELETE.
  Future<void> cambiarEquipo(int idEquipo, {required bool loTiene}) async {
    final escritura = EscrituraLocal(_bd);
    if (loTiene) {
      // Si ya existía (aunque estuviera eliminado), insertar lo reactiva.
      await escritura.insertar('usuario_equipo', {'id_usuario': _idUsuario, 'id_equipo': idEquipo});
    } else {
      await escritura.marcarEliminado(
        'usuario_equipo',
        where: 'id_usuario = ? AND id_equipo = ? AND eliminado = 0',
        whereArgs: [_idUsuario, idEquipo],
      );
    }
  }
}

/// Repositorio del perfil para el usuario actual (null si no hay usuario).
final perfilRepositorioProvider = FutureProvider<PerfilRepositorio?>((ref) async {
  final idUsuario = ref.watch(usuarioActualIdProvider);
  if (idUsuario == null) return null;
  final bd = await ref.watch(baseDatosProvider.future);
  return PerfilRepositorio(bd, idUsuario);
});

/// Datos de la cuenta, el perfil y la última medición.
class ResumenPerfil {
  const ResumenPerfil({
    required this.nombre,
    required this.correo,
    required this.plan,
    this.objetivo,
    this.nivel,
    this.diasPorSemana,
    this.fechaMedicion,
    this.pesoKg,
    this.estaturaCm,
    this.porcentajeGrasa,
  });

  final String nombre;
  final String correo;
  final String plan;
  final String? objetivo;
  final String? nivel;
  final int? diasPorSemana;
  final String? fechaMedicion;
  final double? pesoKg;
  final double? estaturaCm;
  final double? porcentajeGrasa;
}

/// Resumen del usuario actual (null si no hay usuario).
final resumenPerfilProvider = FutureProvider<ResumenPerfil?>((ref) async {
  final idUsuario = ref.watch(usuarioActualIdProvider);
  if (idUsuario == null) return null;
  final bd = await ref.watch(baseDatosProvider.future);

  final usuarios = await bd.rawQuery('''
    SELECT u.nombre, u.correo, p.nombre AS plan
    FROM usuario u
    JOIN plan p ON p.id_plan = u.id_plan
    WHERE u.id_usuario = ? AND u.eliminado = 0
  ''', [idUsuario]);
  if (usuarios.isEmpty) return null;
  final usuario = usuarios.first;

  final perfiles = await bd.rawQuery('''
    SELECT objetivo, nivel_experiencia, dias_por_semana
    FROM perfil_entrenamiento
    WHERE id_usuario = ? AND eliminado = 0
  ''', [idUsuario]);
  final perfil = perfiles.isEmpty ? null : perfiles.first;

  final mediciones = await bd.rawQuery('''
    SELECT fecha, peso_kg, estatura_cm, porcentaje_grasa
    FROM medicion_biometrica
    WHERE id_usuario = ? AND eliminado = 0
    ORDER BY fecha DESC
    LIMIT 1
  ''', [idUsuario]);
  final medicion = mediciones.isEmpty ? null : mediciones.first;

  return ResumenPerfil(
    nombre: usuario['nombre'] as String,
    correo: usuario['correo'] as String,
    plan: usuario['plan'] as String,
    objetivo: perfil?['objetivo'] as String?,
    nivel: perfil?['nivel_experiencia'] as String?,
    diasPorSemana: perfil?['dias_por_semana'] as int?,
    fechaMedicion: medicion?['fecha'] as String?,
    pesoKg: (medicion?['peso_kg'] as num?)?.toDouble(),
    estaturaCm: (medicion?['estatura_cm'] as num?)?.toDouble(),
    porcentajeGrasa: (medicion?['porcentaje_grasa'] as num?)?.toDouble(),
  );
});
