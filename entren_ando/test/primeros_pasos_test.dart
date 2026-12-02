import 'dart:io';

import 'package:entren_ando/app.dart';
import 'package:entren_ando/core/db/base_datos.dart';
import 'package:entren_ando/core/db/usuario_actual.dart';
import 'package:entren_ando/core/diseno.dart';
import 'package:entren_ando/features/perfil/perfil_repositorio.dart';
import 'package:entren_ando/features/perfil/primeros_pasos/pantalla_primeros_pasos.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

class _BdFalsa extends Fake implements Database {}

/// Repositorio en memoria: sin perfil y con un poco de equipo.
class _PerfilFalso extends PerfilRepositorio {
  _PerfilFalso() : super(_BdFalsa(), 'nuevo');

  RespuestasPrimerosPasos? guardadas;

  @override
  Future<List<EquipoUsuario>> equipo() async => const [
        EquipoUsuario(idEquipo: 2, nombre: 'Mancuernas', categoria: 'Peso libre', loTiene: false),
        EquipoUsuario(idEquipo: 5, nombre: 'Máquina de poleas', categoria: 'Máquina', loTiene: false),
        EquipoUsuario(idEquipo: 17, nombre: 'Ligas de resistencia', categoria: 'Accesorio', loTiene: false),
      ];

  @override
  Future<void> guardarPrimerosPasos(RespuestasPrimerosPasos r) async => guardadas = r;
}

/// Pruebas de Primeros pasos (ENT-126). No necesitan emulador.
void main() {
  test('Migración 2: agrega minutos_por_sesion con el mismo CHECK que esquema.sql', () {
    expect(BaseDatos.version, 2);
    final sentencia = BaseDatos.migraciones[2]!.single;
    expect(sentencia, contains('ADD COLUMN minutos_por_sesion INTEGER NULL'));
    expect(sentencia, contains('CHECK (minutos_por_sesion IS NULL OR minutos_por_sesion BETWEEN 15 AND 240)'));
    final esquema = File('lib/core/db/esquema.sql').readAsStringSync();
    expect(esquema, contains('minutos_por_sesion       INTEGER NULL'));
    expect(esquema, contains('CHECK (minutos_por_sesion IS NULL OR minutos_por_sesion BETWEEN 15 AND 240)'));
  });

  test('Validaciones de duración y sexo (CHECK del esquema)', () {
    for (final m in duracionesSesion.keys) {
      expect(ValidarPerfil.minutosPorSesion(minutosDeOpcion(m)), isNull);
    }
    // "Sin límite" se guarda como NULL (sesión completa).
    expect(minutosDeOpcion(sinLimite), isNull);
    expect(ValidarPerfil.minutosPorSesion(null), isNull);
    expect(ValidarPerfil.minutosPorSesion(10), isNotNull);
    expect(ValidarPerfil.minutosPorSesion(241), isNotNull);
    expect(ValidarPerfil.sexo(null), isNull);
    expect(ValidarPerfil.sexo('femenino'), isNull);
    expect(ValidarPerfil.sexo('x'), isNotNull);
    final esquema = File('lib/core/db/esquema.sql').readAsStringSync();
    expect(esquema, contains("sexo IN ('masculino', 'femenino', 'otro')"));
  });

  test('Gimnasio o los dos = todo el equipo; casa = solo lo que eligió', () {
    RespuestasPrimerosPasos r(DondeEntrena d) => RespuestasPrimerosPasos(
          objetivo: 'fuerza', nivel: 'principiante', diasPorSemana: 3, dondeEntrena: d,
          equipoCasa: {2}, pesoKg: 70, estaturaCm: 170, minutosPorSesion: 45,
        );
    expect(r(DondeEntrena.gimnasio).equipoAGuardar([1, 2, 3]), {1, 2, 3});
    expect(r(DondeEntrena.ambos).equipoAGuardar([1, 2, 3]), {1, 2, 3});
    expect(r(DondeEntrena.casa).equipoAGuardar([1, 2, 3]), {2});
  });

  test('Fecha de nacimiento dd/mm/aaaa', () {
    final hoy = DateTime(2026, 12, 1);
    expect(fechaNacimientoDeTexto('15/08/2004', hoy: hoy), '2004-08-15');
    expect(fechaNacimientoDeTexto('31/02/2004', hoy: hoy), isNull);
    expect(fechaNacimientoDeTexto('01/01/2030', hoy: hoy), isNull);
    expect(fechaNacimientoDeTexto('hola', hoy: hoy), isNull);
  });

  test('La fecha se escribe con solo números y las diagonales se ponen solas', () {
    final f = FormatoFechaEscrita();
    String escribir(String texto) => f.formatEditUpdate(TextEditingValue.empty, TextEditingValue(text: texto)).text;
    expect(escribir('1'), '1');
    expect(escribir('15'), '15');
    expect(escribir('150'), '15/0');
    expect(escribir('1508'), '15/08');
    expect(escribir('15082004'), '15/08/2004');
    expect(escribir('150820049'), '15/08/2004'); // máximo 8 números
    expect(escribir('15/08/2004'), '15/08/2004');
    // Al borrar el 0 de "15/0" queda "15", sin diagonal colgando.
    final borrado = f.formatEditUpdate(
      const TextEditingValue(text: '15/0'), const TextEditingValue(text: '15/'));
    expect(borrado.text, '15');
    expect(fechaNacimientoDeTexto(escribir('15082004'), hoy: DateTime(2026, 12, 1)), '2004-08-15');
  });

  test('Sin Primeros pasos solo deja estar en /primeros-pasos (criterio 4)', () {
    const sesion = SesionActual(idUsuario: 'x', correo: 'a@b.mx');
    expect(redirigirSegunSesion(sesion, '/hoy', primerosPendientes: true), '/primeros-pasos');
    expect(redirigirSegunSesion(sesion, '/perfil/ciclos', primerosPendientes: true), '/primeros-pasos');
    expect(redirigirSegunSesion(sesion, '/primeros-pasos', primerosPendientes: true), isNull);
    expect(redirigirSegunSesion(sesion, '/primeros-pasos'), '/hoy');
    expect(redirigirSegunSesion(null, '/primeros-pasos', primerosPendientes: true), '/entrar');
  });

  final temas = {'claro': TemaEntrenAndo.claro(), 'oscuro': TemaEntrenAndo.oscuro()};
  for (final entrada in temas.entries) {
    testWidgets('Contesta todo (casa) y guarda junto al final (${entrada.key})', (tester) async {
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      final repo = _PerfilFalso();
      final rutas = GoRouter(initialLocation: '/primeros-pasos', routes: [
        GoRoute(path: '/primeros-pasos', builder: (_, _) => const PantallaPrimerosPasos()),
        GoRoute(path: '/hoy', builder: (_, _) => const Scaffold(body: Text('HOY'))),
      ]);
      await tester.pumpWidget(ProviderScope(
        overrides: [perfilRepositorioProvider.overrideWith((ref) async => repo)],
        child: MaterialApp.router(theme: entrada.value, routerConfig: rutas),
      ));
      await tester.pumpAndSettle();

      Future<void> tocar(String texto) async {
        await tester.ensureVisible(find.text(texto).first);
        await tester.tap(find.text(texto).first);
        await tester.pumpAndSettle();
      }

      await tocar('Hipertrofia');
      await tocar('Principiante');
      await tocar('4 días');
      await tocar('En casa');
      // Solo ofrece lo que no es máquina.
      expect(find.text('Máquina de poleas'), findsNothing);
      await tocar('Mancuernas');
      await tocar('SIGUIENTE');
      await tester.enterText(find.byType(TextFormField).at(0), '72,5');
      await tester.enterText(find.byType(TextFormField).at(1), '175');
      await tocar('SIGUIENTE');
      await tocar('45 minutos');
      await tocar('Omitir'); // grasa
      await tocar('Omitir'); // lesiones
      expect(repo.guardadas, isNull); // nada guardado hasta terminar
      await tocar('Mujer');
      await tocar('TERMINAR');

      final r = repo.guardadas!;
      expect(r.objetivo, 'hipertrofia');
      expect(r.diasPorSemana, 4);
      expect(r.dondeEntrena, DondeEntrena.casa);
      expect(r.equipoCasa, {2});
      expect(r.pesoKg, 72.5);
      expect(r.minutosPorSesion, 45);
      expect(r.porcentajeGrasa, isNull);
      expect(r.sexo, 'femenino');
      expect(find.text('GENERAR MI RUTINA CON IA'), findsOneWidget);
      await tocar('LA ARMO YO');
      expect(find.text('HOY'), findsOneWidget);
    });
  }
}
