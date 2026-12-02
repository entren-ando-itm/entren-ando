import 'package:entren_ando/features/ia/feedback/mensaje_formateado.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('lee titular, logros y sugerencias con su tipo', () {
    final m = MensajeFormateado.desde(
      'Buena semana de pierna.\n## Lo que hiciste bien\n- Completaste 4 de 4 días.\n'
      '## Para la próxima\n- [comida] Suma proteína en la cena.\n- [constancia] Entrena el jueves.',
    );
    expect(m.titular, 'Buena semana de pierna.');
    expect(m.logros, ['Completaste 4 de 4 días.']);
    expect(m.sugerencias.map((s) => s.tipo), [TipoSugerencia.comida, TipoSugerencia.constancia]);
    expect(m.sugerencias.first.texto, 'Suma proteína en la cena.');
  });

  test('un mensaje viejo queda completo como titular', () {
    final m = MensajeFormateado.desde('Hola, buen trabajo esta semana.');
    expect(m.titular, 'Hola, buen trabajo esta semana.');
    expect(m.logros, isEmpty);
    expect(m.sugerencias, isEmpty);
  });
}
