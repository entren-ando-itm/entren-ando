import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

/// Lo que se va a avisar: el feedback más reciente sin leer que no se había avisado.
typedef FeedbackPorAvisar = ({String idFeedback, String tipoPeriodo});

/// Ruta de la pantalla de feedback (ENT-69) que abre la notificación.
const String rutaFeedback = '/perfil/feedback';

/// "Ya está tu feedback semanal" o "mensual" (ENT-66 criterio 1).
String textoAvisoFeedback(String tipoPeriodo) =>
    'Ya está tu feedback ${tipoPeriodo == 'mensual' ? 'mensual' : 'semanal'}';

/// De los feedback sin leer ([sinLeer], del más reciente al más viejo), cuál
/// avisar y qué ids quedan como avisados. Uno solo aunque lleguen varios.
({FeedbackPorAvisar? aviso, Set<String> avisados}) elegirAvisoFeedback(
  List<Map<String, Object?>> sinLeer,
  Set<String> yaAvisados,
) {
  final nuevos = [for (final f in sinLeer) if (!yaAvisados.contains(f['id_feedback'])) f];
  if (nuevos.isEmpty) return (aviso: null, avisados: yaAvisados);
  final primero = nuevos.first;
  return (
    aviso: (idFeedback: primero['id_feedback']! as String, tipoPeriodo: primero['tipo_periodo']! as String),
    avisados: {...yaAvisados, for (final f in nuevos) f['id_feedback']! as String},
  );
}

/// Muestra la notificación. Se cambia en las pruebas.
abstract class NotificadorFeedback {
  Future<void> mostrar(String texto);
}

/// Notificación local cuando la sincronización baja un feedback nuevo (ENT-66).
///
/// * Se revisa al terminar cada sincronización, con la app abierta o cerrada
///   (`Sincronizacion` y `SegundoPlano`, de lib/core/sync).
/// * Los ids ya avisados se guardan por usuario en shared_preferences (no son
///   datos de salud): el mismo feedback nunca se avisa dos veces.
/// * Al tocarla se abre [rutaFeedback]. El paquete guarda una sola función
///   para los toques, así que el temporizador también pasa [alTocarNotificacion].
class AvisoFeedback implements NotificadorFeedback {
  AvisoFeedback._();

  static final AvisoFeedback instancia = AvisoFeedback._();
  static final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();

  static const int _id = 66;

  /// Canal propio para poder apagarlo sin apagar el del temporizador. El id
  /// no se cambia: Android guarda su configuración la primera vez.
  static const AndroidNotificationDetails _canal = AndroidNotificationDetails(
    'feedback_ia',
    'Feedback de la IA',
    channelDescription: 'Avisa cuando está listo tu feedback semanal o mensual',
    importance: Importance.defaultImportance,
    priority: Priority.defaultPriority,
  );

  /// La pone `main.dart`: abre una ruta con go_router.
  static void Function(String ruta)? abrirRuta;

  static bool _listo = false;

  static String _llave(String idUsuario) => 'entren_ando.feedback_avisado.$idUsuario';

  /// Al tocar cualquier notificación de la app que lleve una ruta.
  static void alTocarNotificacion(NotificationResponse respuesta) {
    final ruta = respuesta.payload;
    if (ruta != null && ruta.startsWith('/')) abrirRuta?.call(ruta);
  }

  static Future<void> _preparar() async {
    if (_listo) return;
    await _plugin.initialize(
      settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
      onDidReceiveNotificationResponse: alTocarNotificacion,
    );
    _listo = true;
  }

  /// En `main.dart`: prepara los toques y, si la app se abrió tocando el
  /// aviso, devuelve la ruta que hay que abrir.
  static Future<String?> iniciar() async {
    try {
      await _preparar();
      final inicio = await _plugin.getNotificationAppLaunchDetails();
      final ruta = inicio?.notificationResponse?.payload;
      return inicio?.didNotificationLaunchApp == true && ruta != null && ruta.startsWith('/') ? ruta : null;
    } catch (e) {
      debugPrint('Entren-Ando: no se prepararon las notificaciones: $e');
      return null;
    }
  }

  /// Pide el permiso de notificaciones (Android 13 o más) a quien ya entró.
  static Future<void> pedirPermiso() async {
    try {
      await _preparar();
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
    } catch (e) {
      debugPrint('Entren-Ando: no se pidió el permiso de notificaciones: $e');
    }
  }

  @override
  Future<void> mostrar(String texto) async {
    await _preparar();
    await _plugin.show(
      id: _id,
      title: texto,
      body: 'Toca para leerlo.',
      notificationDetails: const NotificationDetails(android: _canal),
      payload: rutaFeedback,
    );
  }

  /// Revisa los feedback sin leer de [idUsuario] y avisa del nuevo, si hay.
  /// Nunca lanza: si falla, la sincronización sigue igual.
  static Future<void> revisar(
    DatabaseExecutor bd,
    String idUsuario, {
    NotificadorFeedback? notificador,
  }) async {
    try {
      final sinLeer = await bd.rawQuery(
        'SELECT id_feedback, tipo_periodo FROM feedback_ia '
        'WHERE id_usuario = ? AND leido = 0 AND eliminado = 0 '
        'ORDER BY generado_en DESC',
        [idUsuario],
      );
      if (sinLeer.isEmpty) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload(); // la otra copia (app o segundo plano) pudo escribir
      final yaAvisados = (prefs.getStringList(_llave(idUsuario)) ?? const <String>[]).toSet();
      final eleccion = elegirAvisoFeedback(sinLeer, yaAvisados);
      final aviso = eleccion.aviso;
      if (aviso == null) return;
      // Primero se guarda: si la notificación falla, no se repite en cada sync.
      await prefs.setStringList(_llave(idUsuario), eleccion.avisados.toList());
      await (notificador ?? instancia).mostrar(textoAvisoFeedback(aviso.tipoPeriodo));
    } catch (e) {
      debugPrint('Entren-Ando: no se avisó el feedback: $e');
    }
  }
}
