import 'package:flutter/foundation.dart';

import '../../../core/db/base_datos.dart';
import '../../../core/db/usuario_actual.dart';
import '../perfil_repositorio.dart';

/// true si quien inició sesión todavía no hace Primeros pasos (ENT-126).
///
/// La lee la redirección de `lib/app.dart`: mientras sea true, la app solo
/// muestra `/primeros-pasos`. Se calcula con la base local (existe o no
/// `perfil_entrenamiento` del usuario), así que funciona sin red.
final ValueNotifier<bool> primerosPasosPendiente = ValueNotifier<bool>(false);

abstract final class EstadoPrimerosPasos {
  static bool _escuchando = false;

  /// Revisa al usuario actual y empieza a escuchar los cambios de sesión.
  /// Se llama una vez en `main.dart`, después de `Cuenta.cargar()`.
  static Future<void> iniciar() async {
    if (!_escuchando) {
      _escuchando = true;
      sesionActual.addListener(revisar);
    }
    await revisar();
  }

  /// Vuelve a revisar si falta hacer Primeros pasos.
  static Future<void> revisar() async {
    final sesion = sesionActual.value;
    if (sesion == null || sesion.esDemo) {
      primerosPasosPendiente.value = false;
      return;
    }
    try {
      final bd = await BaseDatos.instancia();
      final falta = await PerfilRepositorio(bd, sesion.idUsuario).necesitaPrimerosPasos();
      // Si cambió la sesión mientras se leía, no pisar el valor del nuevo usuario.
      if (sesionActual.value?.idUsuario == sesion.idUsuario) primerosPasosPendiente.value = falta;
    } catch (_) {
      // Si no se puede leer la base, no se bloquea la app.
      primerosPasosPendiente.value = false;
    }
  }

  /// Se llama al terminar Primeros pasos, justo antes de salir de la pantalla.
  static void terminar() => primerosPasosPendiente.value = false;
}
