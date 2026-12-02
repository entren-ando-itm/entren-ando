import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/db/base_datos.dart';
import '../../../core/db/escritura_local.dart';
import '../../../core/db/usuario_actual.dart';
import '../../nube/cliente_supabase.dart';

/// Mensajes de feedback de la IA (ENT-69 / ENT-116, ENT-115).
///
/// Los crea el servidor (`generar-feedback`, ENT-68) y llegan al celular con la
/// sincronización; aquí solo se leen de la base local (funciona sin internet) y
/// se marca `leido`, que es lo único que el motor de sync sube de esta tabla.

/// Un mensaje de feedback guardado en el celular.
class FeedbackIa {
  const FeedbackIa({
    required this.id,
    required this.tipoPeriodo,
    required this.inicio,
    required this.fin,
    required this.mensaje,
    required this.estancamiento,
    required this.leido,
  });

  final String id;

  /// 'semanal' o 'mensual'.
  final String tipoPeriodo;

  /// Fechas 'AAAA-MM-DD' del periodo que resume.
  final String inicio;
  final String fin;
  final String mensaje;

  /// El servidor detectó un ejercicio con el mismo peso 3 semanas seguidas.
  final bool estancamiento;
  final bool leido;
}

/// Errores con un mensaje en español para el usuario.
class ErrorFeedbackIa implements Exception {
  const ErrorFeedbackIa(this.mensaje);
  final String mensaje;

  @override
  String toString() => mensaje;
}

abstract final class MensajesFeedbackIa {
  static const sinNube = 'Inicia sesión en tu cuenta para generar tu feedback.';
  static const tardo = 'La IA tardó demasiado. Intenta de nuevo en un momento.';
  static const generico = 'No se pudo generar tu feedback. Intenta de nuevo.';
}

/// Llama a `generar-feedback` en modo usuario (`{"ahora": true}`). Se cambia en pruebas.
abstract class ServicioFeedbackIa {
  Future<void> generarAhora();
}

class ServicioFeedbackIaSupabase implements ServicioFeedbackIa {
  static const Duration espera = Duration(seconds: 40);

  @override
  Future<void> generarAhora() async {
    final cliente = ClienteSupabase.cliente;
    if (cliente == null || cliente.auth.currentSession == null) {
      throw const ErrorFeedbackIa(MensajesFeedbackIa.sinNube);
    }
    try {
      await cliente.functions.invoke('generar-feedback', body: {'ahora': true}).timeout(espera);
    } on TimeoutException {
      throw const ErrorFeedbackIa(MensajesFeedbackIa.tardo);
    } on FunctionException catch (e) {
      // La función responde {error: "mensaje en español"}; 429 = ya usó sus 3 de hoy.
      final detalles = e.details;
      final mensaje = detalles is Map && detalles['error'] is String ? detalles['error'] as String : null;
      throw ErrorFeedbackIa(mensaje ?? MensajesFeedbackIa.generico);
    } catch (_) {
      throw const ErrorFeedbackIa(MensajesFeedbackIa.generico);
    }
  }
}

final servicioFeedbackIaProvider = Provider<ServicioFeedbackIa>((ref) => ServicioFeedbackIaSupabase());

class FeedbackRepositorio {
  FeedbackRepositorio(this._bd, this._idUsuario);

  final Database _bd;
  final String _idUsuario;

  /// Del más nuevo al más viejo (criterio 1 de ENT-69).
  Future<List<FeedbackIa>> lista() async {
    final filas = await _bd.rawQuery('''
      SELECT id_feedback, tipo_periodo, periodo_inicio, periodo_fin, mensaje,
             detecto_estancamiento, leido
      FROM feedback_ia
      WHERE id_usuario = ? AND eliminado = 0
      ORDER BY periodo_fin DESC, generado_en DESC
    ''', [_idUsuario]);
    return [
      for (final f in filas)
        FeedbackIa(
          id: f['id_feedback'] as String,
          tipoPeriodo: f['tipo_periodo'] as String,
          inicio: f['periodo_inicio'] as String,
          fin: f['periodo_fin'] as String,
          mensaje: f['mensaje'] as String,
          estancamiento: f['detecto_estancamiento'] == 1,
          leido: f['leido'] == 1,
        ),
    ];
  }

  /// Marca un mensaje como leído (criterio 2): queda pendiente_sync = 1 y el
  /// motor de sync sube solo `leido`.
  Future<void> marcarLeido(String idFeedback) async {
    await EscrituraLocal(_bd).actualizar(
      'feedback_ia',
      {'leido': 1},
      where: 'id_feedback = ? AND id_usuario = ? AND leido = 0',
      whereArgs: [idFeedback, _idUsuario],
    );
  }
}

final feedbackRepositorioProvider = FutureProvider<FeedbackRepositorio?>((ref) async {
  final idUsuario = ref.watch(usuarioActualIdProvider);
  if (idUsuario == null) return null;
  final bd = await ref.watch(baseDatosProvider.future);
  return FeedbackRepositorio(bd, idUsuario);
});

/// Lista de mensajes del usuario actual.
final feedbacksProvider = FutureProvider<List<FeedbackIa>>((ref) async {
  final repositorio = await ref.watch(feedbackRepositorioProvider.future);
  if (repositorio == null) return const [];
  return repositorio.lista();
});

/// Cuántos mensajes sin leer hay (para el número en Perfil).
final feedbacksSinLeerProvider = FutureProvider<int>((ref) async {
  final lista = await ref.watch(feedbacksProvider.future);
  return lista.where((f) => !f.leido).length;
});
