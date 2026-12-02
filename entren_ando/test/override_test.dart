import 'package:entren_ando/features/calendario/override/override_repositorio.dart';
import 'package:flutter_test/flutter_test.dart';

/// Override de días pasados (ENT-70 / ENT-118). Sin emulador.
void main() {
  final hoy = DateTime.utc(2026, 11, 25);

  test('Solo días pasados de los últimos 30: hoy y los futuros no (criterio 4)', () {
    expect(puedeOverride('2026-11-25', hoy: hoy), isFalse); // hoy
    expect(puedeOverride('2026-11-24', hoy: hoy), isTrue); // ayer
    expect(puedeOverride('2026-10-26', hoy: hoy), isTrue); // hace 30 días
    expect(puedeOverride('2026-10-25', hoy: hoy), isFalse); // hace 31 días
    expect(puedeOverride('2026-11-26', hoy: hoy), isFalse); // mañana
  });

  test('Las series forzadas llevan completada_en (para el feedback de la IA)', () {
    final series = seriesCompletas(
      copiadas: const [(pesoKg: 60, repeticiones: 10)],
      seriesObjetivo: 3,
      repsObjetivo: 12,
      pesoObjetivoKg: 50,
      completadaEn: '2026-11-25T07:00:00-06:00',
    );
    expect(series, hasLength(3));
    expect(series.every((s) => s['completada_en'] == '2026-11-25T07:00:00-06:00'), isTrue);
  });

  test('Una sesión copiada incompleta se completa con los objetivos', () {
    final series = seriesCompletas(
      copiadas: const [(pesoKg: 60, repeticiones: 10)],
      seriesObjetivo: 3,
      repsObjetivo: 12,
      pesoObjetivoKg: 50,
      completadaEn: 'x',
    );
    expect(series.map((s) => s['numero_serie']), [1, 2, 3]);
    expect(series[0]['peso_kg'], 60); // copiada
    expect(series[1]['peso_kg'], 50); // objetivo
    expect(series[2]['repeticiones'], 12);
  });

  test('Sin sesión previa usa los objetivos; sin peso objetivo, 0 kg', () {
    final series = seriesCompletas(
      copiadas: const [],
      seriesObjetivo: 2,
      repsObjetivo: 15,
      pesoObjetivoKg: null,
      completadaEn: 'x',
    );
    expect(series, hasLength(2));
    expect(series.first['peso_kg'], 0);
  });

  test('Si la última vez se hicieron más series que el objetivo, se conservan', () {
    final series = seriesCompletas(
      copiadas: const [(pesoKg: 20, repeticiones: 8), (pesoKg: 20, repeticiones: 8), (pesoKg: 22, repeticiones: 6)],
      seriesObjetivo: 2,
      repsObjetivo: 10,
      pesoObjetivoKg: 20,
      completadaEn: 'x',
    );
    expect(series, hasLength(3));
  });

  test('El día solo se puede forzar dentro de las fechas del ciclo', () {
    final sql = OverrideRepositorio.consultaDiaDeRutina;
    expect(sql, contains('c.fecha_inicio <= ?'));
    expect(sql, contains('c.fecha_fin IS NULL OR c.fecha_fin >= ?'));
    expect(sql, contains('d.es_descanso = 0'));
  });
}
