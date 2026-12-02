import 'package:entren_ando/app.dart';
import 'package:entren_ando/core/conectividad/conectividad.dart';
import 'package:entren_ando/core/db/usuario_actual.dart';
import 'package:entren_ando/core/diseno.dart';
import 'package:entren_ando/features/cuenta/cuenta_repositorio.dart';
import 'package:entren_ando/features/cuenta/pantalla_confirmar_correo.dart';
import 'package:entren_ando/features/cuenta/sesion_cuenta.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Red extends DetectorRed {
  _Red(this.disponible);
  final bool disponible;
  @override
  bool build() => disponible;
}

/// Pruebas de "Confirma tu correo" (ENT-122). No necesitan emulador ni Supabase.
void main() {
  test('El código son 6 números (se ignoran los espacios)', () {
    expect(ValidarCuenta.codigo(''), isNotNull);
    expect(ValidarCuenta.codigo(null), isNotNull);
    expect(ValidarCuenta.codigo('12345'), isNotNull);
    expect(ValidarCuenta.codigo('1234567'), isNotNull);
    expect(ValidarCuenta.codigo('12a456'), isNotNull);
    expect(ValidarCuenta.codigo('123456'), isNull);
    expect(ValidarCuenta.codigo(' 123 456 '), isNull);
    expect(ValidarCuenta.limpiarCodigo(' 123 456 '), '123456');
  });

  test('Los mensajes hablan de código, no de enlace', () {
    expect(MensajesCuenta.confirmaTuCorreo, contains('código'));
    expect(MensajesCuenta.correoSinConfirmar, contains('código'));
    expect(MensajesCuenta.correoSinConfirmar, isNot(contains('enlace')));
    expect(MensajesCuenta.codigoIncorrecto, contains('venció'));
  });

  test('El resultado "confirmar" lleva el correo y no es error', () {
    const r = ResultadoCuenta.confirmar('a@b.mx', aviso: MensajesCuenta.confirmaTuCorreo);
    expect(r.bien, isTrue);
    expect(r.correoPorConfirmar, 'a@b.mx');
    expect(const ResultadoCuenta.bien().correoPorConfirmar, isNull);
    expect(Cuenta.esperaReenvio, const Duration(seconds: 60));
  });

  test('Sin sesión se puede estar en /confirmar-correo; con sesión manda a Hoy', () {
    expect(redirigirSegunSesion(null, '/confirmar-correo'), isNull);
    const sesion = SesionActual(idUsuario: 'x', correo: 'a@b.mx');
    expect(redirigirSegunSesion(sesion, '/confirmar-correo'), '/hoy');
  });

  final temas = {'claro': TemaEntrenAndo.claro(), 'oscuro': TemaEntrenAndo.oscuro()};
  for (final entrada in temas.entries) {
    Future<void> abrir(WidgetTester tester, {required bool red, required bool recien}) async {
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [hayRedProvider.overrideWith(() => _Red(red))],
        child: MaterialApp(
          theme: entrada.value,
          home: PantallaConfirmarCorreo(
            datos: DatosConfirmacion(
              correo: 'nueva@correo.mx',
              codigoRecienEnviado: recien,
              aviso: MensajesCuenta.confirmaTuCorreo,
            ),
          ),
        ),
      ));
      await tester.pump();
    }

    TextButton? boton(WidgetTester tester, String texto) =>
        tester.widget<TextButton>(find.ancestor(of: find.textContaining(texto), matching: find.byType(TextButton)).first);

    testWidgets('Recién enviado: reenviar espera 60 s (${entrada.key})', (tester) async {
      await abrir(tester, red: true, recien: true);
      expect(find.textContaining('nueva@correo.mx'), findsOneWidget);
      expect(find.text(MensajesCuenta.confirmaTuCorreo), findsOneWidget);
      expect(find.textContaining('60 s'), findsOneWidget);
      expect(boton(tester, 'Reenviar')!.onPressed, isNull);
      await tester.pump(const Duration(seconds: 59));
      expect(find.textContaining('1 s'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(boton(tester, 'Reenviar')!.onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Código mal escrito: no llama a Supabase y avisa (${entrada.key})', (tester) async {
      await abrir(tester, red: true, recien: false);
      expect(boton(tester, 'Reenviar')!.onPressed, isNotNull);
      await tester.enterText(find.byType(TextFormField), '12');
      await tester.tap(find.text('CONFIRMAR'));
      await tester.pump();
      expect(find.text('El código son 6 números'), findsOneWidget);
    });

    testWidgets('Sin red: botones desactivados y aviso (${entrada.key})', (tester) async {
      await abrir(tester, red: false, recien: false);
      expect(find.text(MensajesCuenta.sinRedCodigo), findsOneWidget);
      expect(boton(tester, 'Reenviar')!.onPressed, isNull);
      expect(find.text('Usar otro correo', skipOffstage: false), findsOneWidget);
    });
  }
}
