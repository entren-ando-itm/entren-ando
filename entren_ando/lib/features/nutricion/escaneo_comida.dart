import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/db/base_datos.dart';
import '../../core/db/fechas.dart';
import '../../core/db/usuario_actual.dart';
import '../nube/cliente_supabase.dart';

/// Escaneo de comida con IA (ENT-65: ENT-110 y ENT-111, RF-07, RN-02).
///
/// La foto se toma con la cámara, se comprime a menos de 1 MB, se manda a la
/// función de Supabase `escanear-comida` (ENT-109, de Pablo) y se descarta: no
/// se guarda ni en el celular ni en la nube. La cuota del día la cuenta el
/// servidor; aquí solo se muestra.

/// Lo que devolvió la IA (respuesta 200 de `escanear-comida`).
class ResultadoEscaneo {
  const ResultadoEscaneo({
    required this.idSolicitud,
    required this.descripcion,
    required this.calorias,
    this.proteinas,
    this.carbohidratos,
    this.grasas,
    this.restantes,
  });

  final String idSolicitud;
  final String descripcion;
  final int calorias;
  final double? proteinas;
  final double? carbohidratos;
  final double? grasas;

  /// Escaneos que quedan hoy; null en Premium (sin límite).
  final int? restantes;

  /// Lee el cuerpo de la respuesta. Si falta algo obligatorio lanza
  /// [ErrorEscaneo] con [MensajesEscaneo.respuestaRara].
  static ResultadoEscaneo deRespuesta(Object? datos) {
    if (datos is! Map) throw const ErrorEscaneo(MensajesEscaneo.respuestaRara);
    final id = datos['id_solicitud'];
    final descripcion = datos['descripcion'];
    final calorias = datos['calorias'];
    if (id is! String || id.length != 36 || descripcion is! String || descripcion.trim().isEmpty || calorias is! num) {
      throw const ErrorEscaneo(MensajesEscaneo.respuestaRara);
    }
    double? gramos(Object? valor) {
      if (valor is! num || valor < 0) return null;
      return (valor * 10).roundToDouble() / 10;
    }

    final texto = descripcion.trim();
    return ResultadoEscaneo(
      idSolicitud: id,
      // Mismo máximo que el registro manual (ValidarComida.maxDescripcion).
      descripcion: texto.length > 120 ? texto.substring(0, 120) : texto,
      calorias: calorias.round().clamp(0, 10000),
      proteinas: gramos(datos['proteinas_g']),
      carbohidratos: gramos(datos['carbohidratos_g']),
      grasas: gramos(datos['grasas_g']),
      restantes: (datos['restantes'] as num?)?.toInt(),
    );
  }
}

/// Qué tipo de error fue, para saber qué ofrecer en la pantalla.
enum TipoErrorEscaneo {
  /// 429: ya usó los escaneos de hoy → registro manual o Premium.
  limite,

  /// 422: la foto no parece comida → tomar otra (no cuenta para el límite).
  noEsComida,

  /// Cualquier otro: mostrar el mensaje y ofrecer registro manual.
  otro,
}

class ErrorEscaneo implements Exception {
  const ErrorEscaneo(this.mensaje, {this.tipo = TipoErrorEscaneo.otro});

  final String mensaje;
  final TipoErrorEscaneo tipo;

  /// Convierte el error de la función en un [ErrorEscaneo]. La función manda
  /// `{error, codigo}` con el mensaje en español: se muestra tal cual.
  static ErrorEscaneo deFuncion(int status, Object? detalles) {
    final mensaje = detalles is Map && detalles['error'] is String && (detalles['error'] as String).trim().isNotEmpty
        ? (detalles['error'] as String).trim()
        : null;
    final codigo = detalles is Map ? detalles['codigo'] : null;
    if (status == 429 || codigo == 'limite_escaneos') {
      return ErrorEscaneo(mensaje ?? MensajesEscaneo.limite, tipo: TipoErrorEscaneo.limite);
    }
    if (status == 422 || codigo == 'no_es_comida') {
      return ErrorEscaneo(mensaje ?? MensajesEscaneo.noEsComida, tipo: TipoErrorEscaneo.noEsComida);
    }
    return ErrorEscaneo(mensaje ??
        switch (status) {
          401 => MensajesEscaneo.sinSesion,
          409 => MensajesEscaneo.sinSincronizar,
          504 => MensajesEscaneo.tardo,
          _ => MensajesEscaneo.generico,
        });
  }

  @override
  String toString() => mensaje;
}

/// Textos de respaldo por si la función no manda su propio mensaje.
class MensajesEscaneo {
  MensajesEscaneo._();

  static const limite = 'Ya usaste tus escaneos con IA de hoy. Regístrala a mano o prueba Premium.';
  static const noEsComida = 'La foto no parece comida. Toma otra con el platillo completo.';
  static const sinSesion = 'Inicia sesión en la nube para escanear con IA.';
  static const sinSincronizar = 'Tu cuenta aún no está en la nube. Sincroniza en Perfil → Respaldo en la nube.';
  static const tardo = 'La IA tardó demasiado. Intenta de nuevo o regístrala a mano.';
  static const generico = 'No se pudo escanear la comida. Intenta de nuevo o regístrala a mano.';
  static const respuestaRara = 'La IA respondió algo que no se pudo leer. Intenta de nuevo.';
  static const fotoPesada = 'La foto quedó muy pesada. Toma otra con menos detalle.';
}

/// Llama a la función `escanear-comida`. Se puede cambiar en pruebas.
abstract class ServicioEscaneo {
  Future<ResultadoEscaneo> escanear(Uint8List foto, {String? texto});
}

class ServicioEscaneoSupabase implements ServicioEscaneo {
  /// El contrato de ENT-109 pide esperar máximo 25 s.
  static const Duration espera = Duration(seconds: 25);

  @override
  Future<ResultadoEscaneo> escanear(Uint8List foto, {String? texto}) async {
    final cliente = ClienteSupabase.cliente;
    if (cliente == null || cliente.auth.currentSession == null) {
      throw const ErrorEscaneo(MensajesEscaneo.sinSesion);
    }
    if (foto.length > FotoComida.maxBytes) throw const ErrorEscaneo(MensajesEscaneo.fotoPesada);
    final nota = texto?.trim() ?? '';
    try {
      final respuesta = await cliente.functions.invoke(
        'escanear-comida',
        body: {
          'imagen_base64': base64Encode(foto),
          'mime': 'image/jpeg',
          if (nota.isNotEmpty) 'texto': nota.length > 200 ? nota.substring(0, 200) : nota,
        },
      ).timeout(espera);
      return ResultadoEscaneo.deRespuesta(respuesta.data);
    } on TimeoutException {
      throw const ErrorEscaneo(MensajesEscaneo.tardo);
    } on FunctionException catch (e) {
      throw ErrorEscaneo.deFuncion(e.status, e.details);
    } on ErrorEscaneo {
      rethrow;
    } catch (_) {
      throw const ErrorEscaneo(MensajesEscaneo.generico);
    }
  }
}

final servicioEscaneoProvider = Provider<ServicioEscaneo>((ref) => ServicioEscaneoSupabase());

/// Toma la foto con la cámara (ENT-110).
class FotoComida {
  FotoComida._();

  /// La función rechaza fotos de 1 MB o más.
  static const int maxBytes = 1000 * 1000;

  /// Lado más largo de la foto. Con calidad 70 una foto así pesa unos 200 a
  /// 400 KB y la IA todavía distingue bien la comida.
  static const double ladoMaximo = 1280;
  static const int calidad = 70;

  /// Abre la cámara y devuelve la foto comprimida en memoria, o null si el
  /// usuario canceló. El archivo temporal que crea la cámara se borra en
  /// cuanto se lee: la foto nunca queda guardada en el celular (criterio 4).
  static Future<Uint8List?> tomar({ImagePicker? selector}) async {
    final archivo = await (selector ?? ImagePicker()).pickImage(
      source: ImageSource.camera,
      maxWidth: ladoMaximo,
      maxHeight: ladoMaximo,
      imageQuality: calidad,
      requestFullMetadata: false,
    );
    if (archivo == null) return null;
    try {
      return await archivo.readAsBytes();
    } finally {
      try {
        await File(archivo.path).delete();
      } catch (_) {
        // Si ya no existe, no pasa nada.
      }
    }
  }
}

/// Escaneos de hoy contra el límite del plan (RN-02). Solo para mostrar: el
/// servidor es el que cuenta de verdad.
class CuotaEscaneos {
  const CuotaEscaneos({required this.usados, required this.maximo, required this.plan});

  final int usados;

  /// `plan.max_escaneos_dia`; null = sin límite (Premium).
  final int? maximo;

  /// Nombre del plan: 'Gratuito' o 'Premium'.
  final String plan;

  bool get agotada => maximo != null && usados >= maximo!;

  /// "Escaneos con IA hoy: 1 de 3 · plan Gratuito"
  String get texto => maximo == null
      ? 'Escaneos con IA hoy: $usados · plan $plan, sin límite'
      : 'Escaneos con IA hoy: ${usados > maximo! ? maximo : usados} de $maximo · plan $plan';

  /// Cuenta en `solicitud_ia` los escaneos completados desde la medianoche de
  /// Ciudad de México, como la función. El límite sale de la tabla `plan`.
  static Future<CuotaEscaneos> leer(DatabaseExecutor bd, String idUsuario, {DateTime? ahora}) async {
    final plan = await bd.rawQuery(
      'SELECT p.nombre, p.max_escaneos_dia FROM usuario u JOIN plan p ON p.id_plan = u.id_plan '
      'WHERE u.id_usuario = ? AND u.eliminado = 0',
      [idUsuario],
    );
    final momento = ahora ?? Fechas.ahoraCdmx();
    final ayer = Fechas.fecha(momento.subtract(const Duration(days: 1)));
    // Se traen desde ayer y se filtran aquí por si alguna fecha bajó de la
    // nube con otro desfase (por ejemplo, en UTC).
    final filas = await bd.rawQuery(
      "SELECT fecha_hora FROM solicitud_ia WHERE id_usuario = ? AND tipo = 'escaneo' "
      "AND estado = 'completada' AND eliminado = 0 AND fecha_hora >= ?",
      [idUsuario, ayer],
    );
    return CuotaEscaneos(
      usados: contarDeHoy([for (final f in filas) f['fecha_hora'] as String], momento),
      maximo: plan.isEmpty ? null : plan.first['max_escaneos_dia'] as int?,
      plan: plan.isEmpty ? 'Gratuito' : plan.first['nombre'] as String,
    );
  }

  /// Cuántas de [fechas] (ISO con desfase) caen en el día de [ahoraCdmx].
  static int contarDeHoy(Iterable<String> fechas, DateTime ahoraCdmx) {
    final hoy = Fechas.fecha(ahoraCdmx);
    var total = 0;
    for (final texto in fechas) {
      final instante = DateTime.tryParse(texto);
      if (instante == null) continue;
      final enCdmx = instante.toUtc().subtract(const Duration(hours: 6));
      if (Fechas.fecha(enCdmx) == hoy) total++;
    }
    return total;
  }
}

/// Cuota del día para el texto de la pestaña Comidas. Se recalcula al
/// invalidar `comidasDeHoyProvider` (después de guardar un escaneo).
final cuotaEscaneosProvider = FutureProvider<CuotaEscaneos?>((ref) async {
  final idUsuario = ref.watch(usuarioActualIdProvider);
  if (idUsuario == null) return null;
  final bd = await ref.watch(baseDatosProvider.future);
  return CuotaEscaneos.leer(bd, idUsuario);
});
