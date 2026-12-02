import 'dart:io';

import 'package:entren_ando/core/diseno.dart';
import 'package:entren_ando/features/nutricion/escaneo_comida.dart';
import 'package:entren_ando/features/nutricion/hoja_escaneo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Pruebas del escaneo de comida con IA (ENT-65: ENT-110 y ENT-111).
/// No necesitan emulador ni red.
void main() {
  const id = '3f2b8c1e-0d4a-4b7e-9a51-6c2f0e8d7b10';

  group('Respuesta 200 de escanear-comida', () {
    test('Se lee con el contrato de ENT-109', () {
      final r = ResultadoEscaneo.deRespuesta({
        'id_solicitud': id,
        'descripcion': ' Tacos de pastor (3) ',
        'calorias': 520,
        'proteinas_g': 24,
        'carbohidratos_g': 48.26,
        'grasas_g': 25,
        'restantes': 2,
      });
      expect(r.idSolicitud, id);
      expect(r.descripcion, 'Tacos de pastor (3)');
      expect(r.calorias, 520);
      expect(r.proteinas, 24);
      expect(r.carbohidratos, 48.3);
      expect(r.restantes, 2);
    });

    test('Premium manda restantes null y las macros pueden faltar', () {
      final r = ResultadoEscaneo.deRespuesta({
        'id_solicitud': id,
        'descripcion': 'Ensalada',
        'calorias': 180.6,
        'restantes': null,
      });
      expect(r.calorias, 181);
      expect(r.proteinas, isNull);
      expect(r.restantes, isNull);
    });

    test('Si falta algo obligatorio, avisa que no se pudo leer', () {
      for (final malo in [
        null,
        'texto',
        {'descripcion': 'Tacos', 'calorias': 500},
        {'id_solicitud': 'corto', 'descripcion': 'Tacos', 'calorias': 500},
        {'id_solicitud': id, 'descripcion': '  ', 'calorias': 500},
        {'id_solicitud': id, 'descripcion': 'Tacos'},
      ]) {
        expect(
          () => ResultadoEscaneo.deRespuesta(malo),
          throwsA(isA<ErrorEscaneo>().having((e) => e.mensaje, 'mensaje', MensajesEscaneo.respuestaRara)),
          reason: '$malo',
        );
      }
    });

    test('Calorías y descripción quedan dentro de las reglas del registro manual', () {
      final r = ResultadoEscaneo.deRespuesta({'id_solicitud': id, 'descripcion': 'x' * 300, 'calorias': 99999});
      expect(r.descripcion.length, 120);
      expect(r.calorias, 10000);
    });
  });

  group('Errores de la función', () {
    test('429 es el límite del día y muestra el mensaje del servidor', () {
      final e = ErrorEscaneo.deFuncion(429, {'error': 'Ya usaste tus 3 escaneos de hoy.', 'codigo': 'limite_escaneos'});
      expect(e.tipo, TipoErrorEscaneo.limite);
      expect(e.mensaje, 'Ya usaste tus 3 escaneos de hoy.');
    });

    test('422 es "no es comida"; sin mensaje usa el de respaldo', () {
      final e = ErrorEscaneo.deFuncion(422, {'codigo': 'no_es_comida'});
      expect(e.tipo, TipoErrorEscaneo.noEsComida);
      expect(e.mensaje, MensajesEscaneo.noEsComida);
    });

    test('Los demás códigos ofrecen el registro manual', () {
      expect(ErrorEscaneo.deFuncion(401, null).mensaje, MensajesEscaneo.sinSesion);
      expect(ErrorEscaneo.deFuncion(409, {}).mensaje, MensajesEscaneo.sinSincronizar);
      expect(ErrorEscaneo.deFuncion(504, null).mensaje, MensajesEscaneo.tardo);
      expect(ErrorEscaneo.deFuncion(500, null).tipo, TipoErrorEscaneo.otro);
    });
  });

  group('Cuota del día (RN-02)', () {
    test('Texto como en 06_comidas.png', () {
      expect(const CuotaEscaneos(usados: 1, maximo: 3, plan: 'Gratuito').texto,
          'Escaneos con IA hoy: 1 de 3 · plan Gratuito');
      expect(const CuotaEscaneos(usados: 5, maximo: null, plan: 'Premium').texto,
          'Escaneos con IA hoy: 5 · plan Premium, sin límite');
    });

    test('Se agota al llegar al máximo; Premium nunca', () {
      expect(const CuotaEscaneos(usados: 2, maximo: 3, plan: 'Gratuito').agotada, isFalse);
      expect(const CuotaEscaneos(usados: 3, maximo: 3, plan: 'Gratuito').agotada, isTrue);
      expect(const CuotaEscaneos(usados: 40, maximo: null, plan: 'Premium').agotada, isFalse);
    });

    test('Cuenta desde la medianoche de Ciudad de México, aunque la fecha venga en UTC', () {
      // 1 de diciembre de 2026, 10:00 en Ciudad de México.
      final ahora = DateTime.utc(2026, 12, 1, 10);
      final fechas = [
        '2026-12-01T00:05:00-06:00', // hoy, recién pasada la medianoche
        '2026-12-01T09:30:00-06:00', // hoy
        '2026-12-01T05:30:00+00:00', // 23:30 de ayer en CDMX: no cuenta
        '2026-12-01T15:00:00+00:00', // 9:00 de hoy en CDMX
        '2026-11-30T23:59:00-06:00', // ayer
        'no es fecha',
      ];
      expect(CuotaEscaneos.contarDeHoy(fechas, ahora), 3);
    });

    test('El límite sale de la tabla plan, no de un número fijo', () {
      final codigo = File('lib/features/nutricion/escaneo_comida.dart').readAsStringSync();
      expect(codigo, contains('max_escaneos_dia'));
      expect(codigo, isNot(contains(RegExp(r'maximo:\s*3'))));
    });
  });

  test('La foto se comprime a menos de 1 MB y la app no llama a Gemini', () {
    expect(FotoComida.maxBytes, lessThanOrEqualTo(1000 * 1000));
    final carpeta = Directory('lib/features/nutricion');
    for (final archivo in carpeta.listSync().whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final texto = archivo.readAsStringSync().toLowerCase();
      expect(texto, isNot(contains('generativelanguage')), reason: archivo.path);
      expect(texto, isNot(contains('gemini_api_key')), reason: archivo.path);
    }
  });

  for (final tema in {'claro': TemaEntrenAndo.claro(), 'oscuro': TemaEntrenAndo.oscuro()}.entries) {
    testWidgets('Con el límite alcanzado ofrece registro manual o Premium sin abrir la cámara (${tema.key})',
        (tester) async {
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          theme: tema.value,
          home: const Scaffold(body: SingleChildScrollView(child: HojaEscaneo(limiteAlcanzado: true))),
        ),
      ));
      await tester.pump();
      expect(find.text(MensajesEscaneo.limite), findsOneWidget);
      expect(find.text('REGISTRAR A MANO'), findsOneWidget);
      expect(find.text('VER PREMIUM'), findsOneWidget);
      expect(find.text('TOMAR FOTO'), findsNothing);
    });
  }
}
