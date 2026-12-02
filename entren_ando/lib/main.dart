import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'app.dart';
import 'core/db/base_datos.dart';
import 'core/db/plan_local.dart';
import 'core/db/usuario_actual.dart';
import 'core/sync/segundo_plano.dart';
import 'core/tema/modo_tema.dart';
import 'features/cuenta/sesion_cuenta.dart';
import 'features/nube/cliente_supabase.dart';
import 'features/ia/feedback/aviso_feedback.dart';
import 'features/perfil/primeros_pasos/estado_primeros_pasos.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Nombres de días y meses en español para DateFormat (paquete intl).
  await initializeDateFormatting('es');
  // Modo claro u oscuro que eligió el usuario (Perfil → Ajustes → Tema).
  await ModoTema.cargar();
  // Conexión con Supabase para respaldar en la nube (ENT-44). Sin el archivo
  // .env la app funciona igual, sin sincronizar.
  await ClienteSupabase.iniciar();
  // Sesión guardada: si ya entraste antes, abre directo en Hoy, aun sin
  // internet (ENT-41).
  await Cuenta.cargar();
  // ENT-126: si quien entró todavía no hace Primeros pasos, la app abre ahí.
  await EstadoPrimerosPasos.iniciar();
  // ENT-52: si la prueba de Premium venció sin red, vuelve a Gratuito.
  final usuario = sesionActual.value?.idUsuario;
  if (usuario != null) await PlanLocal.revisarVencimiento(await BaseDatos.instancia(), usuario);
  // Sincronización cada 15 minutos con red, aunque la app esté cerrada (ENT-53).
  await SegundoPlano.programar();
  // ENT-66: tocar el aviso del feedback abre su pantalla.
  AvisoFeedback.abrirRuta = rutas.go;
  final rutaInicial = await AvisoFeedback.iniciar();
  if (usuario != null) unawaited(AvisoFeedback.pedirPermiso());
  runApp(const ProviderScope(child: EntrenAndoApp()));
  if (rutaInicial != null) WidgetsBinding.instance.addPostFrameCallback((_) => rutas.go(rutaInicial));
}
