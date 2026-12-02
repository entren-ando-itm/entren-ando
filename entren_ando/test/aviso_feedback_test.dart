import 'package:entren_ando/features/ia/feedback/aviso_feedback.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

/// Base en memoria que solo responde la consulta de feedback sin leer.
class _BdFalsa extends Fake implements DatabaseExecutor {
  List<Map<String, Object?>> filas = [];
  List<Object?>? argumentos;

  @override
  Future<List<Map<String, Object?>>> rawQuery(String sql, [List<Object?>? arguments]) async {
    expect(sql, contains('leido = 0'));
    expect(sql, contains('eliminado = 0'));
    argumentos = arguments;
    return filas;
  }
}

class _Notificador implements NotificadorFeedback {
  final textos = <String>[];
  @override
  Future<void> mostrar(String texto) async => textos.add(texto);
}

Map<String, Object?> _fb(String id, String tipo) => {'id_feedback': id, 'tipo_periodo': tipo};

/// Pruebas del aviso de feedback nuevo (ENT-66). No necesitan emulador.
void main() {
  test('Texto semanal o mensual (criterio 1)', () {
    expect(textoAvisoFeedback('semanal'), 'Ya está tu feedback semanal');
    expect(textoAvisoFeedback('mensual'), 'Ya está tu feedback mensual');
  });

  test('Varios nuevos: uno solo, el más reciente, y todos quedan avisados', () {
    final e = elegirAvisoFeedback([_fb('b', 'mensual'), _fb('a', 'semanal')], {});
    expect(e.aviso, (idFeedback: 'b', tipoPeriodo: 'mensual'));
    expect(e.avisados, {'a', 'b'});
  });

  test('Lo ya avisado no se vuelve a avisar (criterio 2)', () {
    expect(elegirAvisoFeedback([_fb('a', 'semanal')], {'a'}).aviso, isNull);
    final e = elegirAvisoFeedback([_fb('c', 'semanal'), _fb('a', 'semanal')], {'a'});
    expect(e.aviso?.idFeedback, 'c');
  });

  test('revisar: avisa una vez, guarda por usuario y no repite', () async {
    SharedPreferences.setMockInitialValues({});
    final bd = _BdFalsa()..filas = [_fb('f1', 'semanal')];
    final n = _Notificador();

    await AvisoFeedback.revisar(bd, 'u1', notificador: n);
    expect(bd.argumentos, ['u1']);
    expect(n.textos, ['Ya está tu feedback semanal']);

    await AvisoFeedback.revisar(bd, 'u1', notificador: n);
    expect(n.textos, hasLength(1));

    // Otro usuario en el mismo celular sí recibe el suyo.
    await AvisoFeedback.revisar(bd, 'u2', notificador: n);
    expect(n.textos, hasLength(2));

    // Sin nada sin leer, no hay aviso.
    bd.filas = [];
    await AvisoFeedback.revisar(bd, 'u3', notificador: n);
    expect(n.textos, hasLength(2));
  });

  test('Tocar la notificación abre la pantalla de feedback (criterio 3)', () {
    String? abierta;
    AvisoFeedback.abrirRuta = (ruta) => abierta = ruta;
    addTearDown(() => AvisoFeedback.abrirRuta = null);
    AvisoFeedback.alTocarNotificacion(const NotificationResponse(
      notificationResponseType: NotificationResponseType.selectedNotification,
      payload: rutaFeedback,
    ));
    expect(abierta, '/perfil/feedback');
    abierta = null;
    AvisoFeedback.alTocarNotificacion(const NotificationResponse(
      notificationResponseType: NotificationResponseType.selectedNotification,
    ));
    expect(abierta, isNull);
  });
}
