import 'package:entren_ando/core/conectividad/conectividad.dart';
import 'package:entren_ando/core/diseno.dart';
import 'package:entren_ando/features/ia/feedback/comida_alcanza.dart';
import 'package:entren_ando/features/ia/feedback/comparacion.dart';
import 'package:entren_ando/features/ia/feedback/feedback_repositorio.dart';
import 'package:entren_ando/features/ia/feedback/pantalla_feedback.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

class _SinRed extends DetectorRed {
  @override
  bool build() => false;
}

/// Pantalla de mensajes de feedback (ENT-69 / ENT-116). Sin base ni red.
void main() {
  setUpAll(() => initializeDateFormatting('es'));

  const semanal = FeedbackIa(
    id: 'f2',
    tipoPeriodo: 'semanal',
    inicio: '2026-11-23',
    fin: '2026-11-29',
    mensaje: 'Buena semana: completaste 3 de 4 días.',
    estancamiento: true,
    leido: false,
  );
  const mensual = FeedbackIa(
    id: 'f1',
    tipoPeriodo: 'mensual',
    inicio: '2026-10-01',
    fin: '2026-10-31',
    mensaje: 'Buen mes.',
    estancamiento: false,
    leido: true,
  );

  test('textoPeriodo: semana dentro del mes, entre meses y mes completo', () {
    expect(textoPeriodo(semanal), 'Semanal · 23 al 29 de noviembre');
    expect(
      textoPeriodo(const FeedbackIa(
        id: 'x', tipoPeriodo: 'semanal', inicio: '2026-11-30', fin: '2026-12-06',
        mensaje: '', estancamiento: false, leido: true,
      )),
      'Semanal · 30 de noviembre al 6 de diciembre',
    );
    expect(textoPeriodo(mensual), 'Mensual · octubre de 2026');
  });

  test('calcularComidaAlcanza: promedio por día contra lo que necesitas', () {
    final c = calcularComidaAlcanza(
      semanal: true,
      comidas: const [
        (fecha: '2026-11-29', calorias: 1000, proteinas: 50),
        (fecha: '2026-11-29', calorias: 800, proteinas: 40),
        (fecha: '2026-11-30', calorias: 2000, proteinas: 104),
      ],
      pesoKg: 72,
      estaturaCm: 172,
      edad: 21,
      sexo: 'masculino',
      diasPorSemana: 3,
      objetivo: 'hipertrofia',
    );
    // Basal 10·72 + 6.25·172 − 5·21 + 5 = 1695; × 1.55 × 1.1 ≈ 2890.
    expect(c.necesidades!.calorias, 2890);
    expect((c.necesidades!.proteinaMin, c.necesidades!.proteinaMax), (115, 158));
    expect((c.diasConRegistro, c.caloriasDia, c.proteinaDia), (2, 1900, 97));
    expect((c.proteina, c.calorias), (Nivel.falta, Nivel.falta));
    expect(c.falta, isNull);
    expect(c.paraObjetivo, 'para ganar músculo');
  });

  test('calcularComidaAlcanza: sin peso o sin comidas dice qué falta', () {
    final sinPeso = calcularComidaAlcanza(semanal: false, comidas: const [], diasPorSemana: 3);
    expect(sinPeso.falta, contains('peso y estatura'));
    final sinComidas = calcularComidaAlcanza(
      semanal: false, comidas: const [], pesoKg: 70, estaturaCm: 170, diasPorSemana: 3);
    expect(sinComidas.falta, contains('Registra tus comidas'));
    expect(edadEn('2005-12-01', '2026-11-30'), 20);
  });

  test('calcularComparacion: semana contra la anterior', () {
    final c = calcularComparacion(
      semanal: true,
      hoy: '2026-11-30',
      sesiones: const [
        (fecha: '2026-11-24', estado: 'completa'),
        (fecha: '2026-11-26', estado: 'completa'),
        (fecha: '2026-11-27', estado: 'parcial'),
        (fecha: '2026-11-18', estado: 'completa'),
      ],
      series: const [
        (fecha: '2026-11-24', idEjercicio: 1, nombre: 'Press de banca', pesoKg: 62.5, repeticiones: 8),
        (fecha: '2026-11-17', idEjercicio: 1, nombre: 'Press de banca', pesoKg: 60, repeticiones: 8),
        (fecha: '2026-11-25', idEjercicio: 2, nombre: 'Dominadas', pesoKg: 0, repeticiones: 10),
      ],
      mediciones: const [(fecha: '2026-11-20', pesoKg: 75), (fecha: '2026-11-29', pesoKg: 74.2)],
    );
    expect(c.completos, 2);
    expect(c.completosAntes, 1);
    expect(c.volumenKg, 500);
    expect(c.volumenAntesKg, 480);
    expect(c.subieron.single.nombre, 'Press de banca');
    expect(c.pesoAntes, 75);
    expect(c.pesoAhora, 74.2);
    expect(c.pesoDesde, '2026-11-20');
    expect((c.inicio, c.inicioAntes, c.finAntes), ('2026-11-24', '2026-11-17', '2026-11-23'));
  });

  final temas = {'claro': TemaEntrenAndo.claro(), 'oscuro': TemaEntrenAndo.oscuro()};
  for (final entrada in temas.entries) {
    testWidgets('Lista con sin leer, estancamiento y sin red (${entrada.key})', (tester) async {
      tester.view.physicalSize = const Size(1200, 6000);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          feedbacksProvider.overrideWith((ref) async => const [semanal, mensual]),
          hayRedProvider.overrideWith(() => _SinRed()),
          comidaAlcanzaProvider.overrideWith((ref) async => calcularComidaAlcanza(
                semanal: true,
                comidas: const [
                  (fecha: '2026-11-29', calorias: 1800, proteinas: 90),
                  (fecha: '2026-11-30', calorias: 2000, proteinas: 104),
                ],
                pesoKg: 72,
                estaturaCm: 172,
                edad: 21,
                sexo: 'masculino',
                diasPorSemana: 3,
                objetivo: 'hipertrofia',
              )),
          comparacionProvider.overrideWith((ref) async => calcularComparacion(
                semanal: true,
                hoy: '2026-11-30',
                sesiones: const [
                  (fecha: '2026-11-24', estado: 'completa'),
                  (fecha: '2026-11-26', estado: 'completa'),
                  (fecha: '2026-11-18', estado: 'completa'),
                ],
                series: const [
                  (fecha: '2026-11-24', idEjercicio: 1, nombre: 'Press de banca', pesoKg: 62.5, repeticiones: 8),
                  (fecha: '2026-11-17', idEjercicio: 1, nombre: 'Press de banca', pesoKg: 60, repeticiones: 8),
                ],
                mediciones: const [(fecha: '2026-11-20', pesoKg: 75), (fecha: '2026-11-29', pesoKg: 74.2)],
              )),
        ],
        child: MaterialApp(theme: entrada.value, home: const PantallaFeedback()),
      ));
      await tester.pumpAndSettle();

      expect(find.text('Semanal · 23 al 29 de noviembre'), findsOneWidget);
      expect(find.text('Mensual · octubre de 2026'), findsOneWidget);
      expect(find.text('Sin leer'), findsOneWidget);
      expect(find.textContaining('Estancamiento'), findsOneWidget);
      expect(find.text('¿TU COMIDA ALCANZA?'), findsOneWidget);
      expect(find.text('Proteína al día · Te falta\nNecesitas 115 a 158 g'), findsOneWidget);
      expect(find.text('ÚLTIMOS 7 DÍAS'), findsOneWidget);
      expect(find.text('Comparado con el 17 al 23 de noviembre'), findsOneWidget);
      expect(find.text('Días completos\nAntes: 1 (1 más)'), findsOneWidget);
      expect(find.text('Peso total levantado\nAntes: 480 kg (20 kg más)'), findsOneWidget);
      expect(find.text('Peso corporal · 0.8 kg menos desde el 20 de noviembre'), findsOneWidget);
      expect(find.text('60 → 62.5 kg'), findsOneWidget);
      // Sin red: el botón se ve desactivado y se avisa qué hacer.
      expect(find.text('Necesita internet. Tus mensajes guardados se pueden leer sin conexión.'), findsOneWidget);
    });
  }
}
