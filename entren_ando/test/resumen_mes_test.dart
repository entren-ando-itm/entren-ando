import 'package:entren_ando/core/diseno.dart';
import 'package:entren_ando/features/calendario/resumen_mes.dart';
import 'package:flutter_test/flutter_test.dart';

/// Resumen del mes (ENT-71 / ENT-119). Sin emulador.
void main() {
  test('Cumplimiento: completos + mitad de parciales entre los días que tocaba entrenar', () {
    final r = calcularResumen(
      conteo: const {
        EstadoDia.completo: 4,
        EstadoDia.parcial: 2,
        EstadoDia.sinActividad: 4,
        EstadoDia.descanso: 10,
      },
      series: const [],
    );
    expect(r.porcentaje, 50); // (4 + 1) / 10
  });

  test('Hoy no cuenta mientras siga sin registro', () {
    final r = calcularResumen(
      conteo: const {EstadoDia.completo: 1, EstadoDia.hoy: 1, EstadoDia.futuro: 5},
      series: const [],
    );
    expect(r.porcentaje, 100); // solo el día completo
  });

  test('Sin días de entrenamiento todavía no hay porcentaje', () {
    final r = calcularResumen(conteo: const {EstadoDia.descanso: 3}, series: const []);
    expect(r.porcentaje, isNull);
  });

  test('Volumen = suma de peso × repeticiones', () {
    final r = calcularResumen(conteo: const {}, series: const [
      (fecha: '2026-11-02', idEjercicio: 1, nombre: 'Sentadilla', pesoKg: 60, repeticiones: 10),
      (fecha: '2026-11-02', idEjercicio: 1, nombre: 'Sentadilla', pesoKg: 62.5, repeticiones: 8),
      (fecha: '2026-11-02', idEjercicio: 2, nombre: 'Plancha', pesoKg: 0, repeticiones: 45),
    ]);
    expect(r.volumenKg, 1100);
  });

  test('Progreso con peso: el más alto de la primera sesión contra el más alto de la última', () {
    final r = calcularResumen(conteo: const {}, series: const [
      // Primera sesión: calienta con 40 y llega a 60.
      (fecha: '2026-11-02', idEjercicio: 1, nombre: 'Sentadilla', pesoKg: 40, repeticiones: 10),
      (fecha: '2026-11-02', idEjercicio: 1, nombre: 'Sentadilla', pesoKg: 60, repeticiones: 8),
      // Última sesión: llega a 70 y termina más ligero.
      (fecha: '2026-11-23', idEjercicio: 1, nombre: 'Sentadilla', pesoKg: 70, repeticiones: 6),
      (fecha: '2026-11-23', idEjercicio: 1, nombre: 'Sentadilla', pesoKg: 50, repeticiones: 10),
    ]);
    expect(r.top, hasLength(1));
    expect(r.top.first.primero, 60);
    expect(r.top.first.ultimo, 70);
    expect(r.top.first.diferencia, 10);
    expect(r.top.first.unidad, 'kg');
  });

  test('Progreso sin peso: se comparan las repeticiones', () {
    final r = calcularResumen(conteo: const {}, series: const [
      (fecha: '2026-11-03', idEjercicio: 5, nombre: 'Dominadas', pesoKg: 0, repeticiones: 8),
      (fecha: '2026-11-24', idEjercicio: 5, nombre: 'Dominadas', pesoKg: 0, repeticiones: 12),
    ]);
    expect(r.top.single.enRepeticiones, isTrue);
    expect(r.top.single.diferencia, 4);
    expect(r.top.single.unidad, 'reps');
  });

  test('Con una sola sesión o sin mejora no hay progreso', () {
    final r = calcularResumen(conteo: const {}, series: const [
      (fecha: '2026-11-03', idEjercicio: 1, nombre: 'Remo', pesoKg: 30, repeticiones: 10),
      (fecha: '2026-11-03', idEjercicio: 1, nombre: 'Remo', pesoKg: 35, repeticiones: 8),
      (fecha: '2026-11-04', idEjercicio: 2, nombre: 'Curl', pesoKg: 12, repeticiones: 10),
      (fecha: '2026-11-20', idEjercicio: 2, nombre: 'Curl', pesoKg: 10, repeticiones: 10),
    ]);
    expect(r.top, isEmpty);
  });

  test('Top 3 ordenado por mejora', () {
    final r = calcularResumen(conteo: const {}, series: const [
      (fecha: '2026-11-02', idEjercicio: 1, nombre: 'Sentadilla', pesoKg: 100, repeticiones: 5),
      (fecha: '2026-11-02', idEjercicio: 2, nombre: 'Press', pesoKg: 40, repeticiones: 8),
      (fecha: '2026-11-02', idEjercicio: 3, nombre: 'Dominadas', pesoKg: 0, repeticiones: 5),
      (fecha: '2026-11-02', idEjercicio: 4, nombre: 'Curl', pesoKg: 10, repeticiones: 10),
      (fecha: '2026-11-25', idEjercicio: 1, nombre: 'Sentadilla', pesoKg: 105, repeticiones: 5),
      (fecha: '2026-11-25', idEjercicio: 2, nombre: 'Press', pesoKg: 50, repeticiones: 8),
      (fecha: '2026-11-25', idEjercicio: 3, nombre: 'Dominadas', pesoKg: 0, repeticiones: 10),
      (fecha: '2026-11-25', idEjercicio: 4, nombre: 'Curl', pesoKg: 11, repeticiones: 10),
    ]);
    expect(r.top.map((p) => p.nombre), ['Dominadas', 'Press', 'Curl']);
  });

  test('Solo cuenta las series hechas, igual que el feedback de la IA', () {
    expect(consultaSeriesDelMes, contains('x.completada_en IS NOT NULL'));
  });
}
