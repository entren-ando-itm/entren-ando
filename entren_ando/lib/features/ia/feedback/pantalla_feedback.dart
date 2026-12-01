import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/conectividad/boton_con_red.dart';
import '../../../core/diseno.dart';
import '../../../core/sync/sincronizacion.dart';
import 'comida_alcanza.dart';
import 'comparacion.dart';
import 'feedback_repositorio.dart';
import 'mensaje_formateado.dart';

/// Perfil → Mensajes de la IA (ENT-69 / ENT-116, ENT-115).
///
/// Lista del más nuevo al más viejo con su tipo y periodo, "Sin leer" y
/// "Estancamiento". Al abrir uno se ve completo en una hoja y se marca leído.
/// Todo sale de la base local, así que funciona sin internet; solo "Generar
/// ahora" necesita red (RNF-02).
class PantallaFeedback extends ConsumerStatefulWidget {
  const PantallaFeedback({super.key});

  @override
  ConsumerState<PantallaFeedback> createState() => _PantallaFeedbackState();
}

class _PantallaFeedbackState extends ConsumerState<PantallaFeedback> {
  bool _generando = false;
  String? _error;

  Future<void> _generar() async {
    setState(() {
      _generando = true;
      _error = null;
    });
    try {
      // Primero sube lo último que registraste, para que la IA lo tome en cuenta.
      await ref.read(sincronizacionProvider.notifier).sincronizar();
      await ref.read(servicioFeedbackIaProvider).generarAhora();
      // El mensaje nuevo lo guarda el servidor: se baja con la sincronización.
      await ref.read(sincronizacionProvider.notifier).sincronizar();
      ref.invalidate(feedbacksProvider);
    } on ErrorFeedbackIa catch (e) {
      if (mounted) setState(() => _error = e.mensaje);
    } finally {
      if (mounted) setState(() => _generando = false);
    }
  }

  Future<void> _abrir(FeedbackIa f) async {
    if (!f.leido) {
      final repositorio = await ref.read(feedbackRepositorioProvider.future);
      await repositorio?.marcarLeido(f.id);
      ref.invalidate(feedbacksProvider);
    }
    if (!mounted) return;
    await mostrarHojaInferior<void>(
      context: context,
      constructor: (contexto) => _HojaMensaje(feedback: f),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lista = ref.watch(feedbacksProvider);
    final textos = Theme.of(context).textTheme;

    return Scaffold(
      body: ContenidoPantalla(
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: BotonCircular(
              icono: Icons.arrow_back_rounded,
              descripcion: 'Volver',
              alPresionar: () => context.pop(),
            ),
          ),
          const SizedBox(height: Medidas.espacio4),
          const EncabezadoPantalla(
            etiqueta: 'Entrenamiento',
            titulo: 'Mensajes',
            subtitulo: 'Lo que la IA ve en tus entrenamientos',
          ),
          const SizedBox(height: Medidas.espacio5),
          // Decisión del PO (30/11): comparación con el periodo anterior, calculada en el celular.
          const _Comparacion(),
          ...lista.when(
            loading: () => const [Center(child: CircularProgressIndicator())],
            error: (error, _) => [Aviso('No se pudieron leer tus mensajes: $error', icono: Icons.error_outline_rounded)],
            data: (mensajes) => mensajes.isEmpty
                ? const [
                    Aviso(
                      'Todavía no tienes mensajes. Llegan solos según tu plan: cada mes en Gratuito y cada '
                      'semana en Premium.',
                    ),
                  ]
                : [
                    for (final f in mensajes) ...[
                      _TarjetaMensaje(feedback: f, alTocar: () => _abrir(f)),
                      const SizedBox(height: Medidas.espacio3),
                    ],
                  ],
          ),
          const SizedBox(height: Medidas.espacio4),
          if (_error != null) ...[
            Aviso(_error!, icono: Icons.error_outline_rounded),
            const SizedBox(height: Medidas.espacio3),
          ],
          // ENT-115: generar en el momento (para la demo y pruebas), máximo 3 al día.
          BotonConRed(
            avisoSinRed: 'Necesita internet. Tus mensajes guardados se pueden leer sin conexión.',
            alPresionar: _generando ? null : _generar,
            boton: (alPresionar) => BotonSecundario(
              texto: _generando ? 'Generando…' : 'Generar feedback ahora',
              icono: Icons.auto_awesome_outlined,
              alPresionar: alPresionar,
            ),
          ),
          const SizedBox(height: Medidas.espacio2),
          Text(
            'Analiza tus entrenamientos, comida y peso hasta hoy. Puedes generar 1 al día si registraste algo nuevo.',
            style: textos.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

/// "Semanal · 23 al 29 de noviembre" o "Mensual · noviembre de 2026".
String textoPeriodo(FeedbackIa f) {
  final inicio = DateTime.parse(f.inicio);
  final fin = DateTime.parse(f.fin);
  final tipo = f.tipoPeriodo == 'semanal' ? 'Semanal' : 'Mensual';
  final esMesCompleto = inicio.day == 1 && DateTime(fin.year, fin.month, fin.day + 1).day == 1 &&
      inicio.month == fin.month && inicio.year == fin.year;
  if (esMesCompleto) return '$tipo · ${DateFormat("MMMM 'de' y", 'es').format(inicio)}';
  final finTexto = DateFormat("d 'de' MMMM", 'es').format(fin);
  final inicioTexto = inicio.month == fin.month
      ? '${inicio.day}'
      : DateFormat("d 'de' MMMM", 'es').format(inicio);
  return '$tipo · $inicioTexto al $finTexto';
}

class _TarjetaMensaje extends StatelessWidget {
  const _TarjetaMensaje({required this.feedback, required this.alTocar});

  final FeedbackIa feedback;
  final VoidCallback alTocar;

  @override
  Widget build(BuildContext context) {
    final textos = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      label: '${textoPeriodo(feedback)}${feedback.leido ? '' : ', sin leer'}'
          '${feedback.estancamiento ? ', detectó estancamiento' : ''}',
      child: Tarjeta(
        alTocar: alTocar,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(textoPeriodo(feedback), style: textos.titleMedium)),
                if (!feedback.leido) const Pastilla('Sin leer', resaltada: true, chica: true),
              ],
            ),
            const SizedBox(height: Medidas.espacio2),
            Text(
              MensajeFormateado.desde(feedback.mensaje).titular,
              style: textos.bodyMedium,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            if (feedback.estancamiento) ...[
              const SizedBox(height: Medidas.espacio3),
              const Pastilla('Estancamiento', icono: Icons.trending_flat_rounded, chica: true, nivel: 2),
            ],
          ],
        ),
      ),
    );
  }
}

class _HojaMensaje extends StatelessWidget {
  const _HojaMensaje({required this.feedback});

  final FeedbackIa feedback;

  @override
  Widget build(BuildContext context) {
    final textos = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EncabezadoHoja(
          titulo: feedback.tipoPeriodo == 'semanal' ? 'Tu semana' : 'Tu mes',
          subtitulo: textoPeriodo(feedback),
        ),
        const SizedBox(height: Medidas.espacio4),
        _CuerpoMensaje(mensaje: MensajeFormateado.desde(feedback.mensaje)),
        if (feedback.estancamiento) ...[
          const SizedBox(height: Medidas.espacio4),
          const Aviso(
            'Detectamos un ejercicio con el mismo peso 3 semanas seguidas. Si te sientes bien, prueba '
            'subir un poco el peso o las repeticiones.',
            icono: Icons.trending_flat_rounded,
          ),
        ],
        const SizedBox(height: Medidas.espacio4),
        BotonTexto(texto: 'Cerrar', anchoCompleto: true, alPresionar: () => Navigator.pop(context)),
      ],
    );
  }
}

/// "Tu mes vs el anterior": días completos, volumen y peso, y quién subió de peso.
class _Comparacion extends ConsumerWidget {
  const _Comparacion();

  static final _miles = NumberFormat.decimalPattern('es_MX');

  static String _numero(double n) =>
      n % 1 == 0 ? _miles.format(n.round()) : NumberFormat('#,##0.0', 'es_MX').format(n);

  static String _dia(String fecha) => DateFormat("d 'de' MMMM", 'es').format(DateTime.parse(fecha));

  /// "1 al 31 de octubre" o "24 de octubre al 2 de noviembre".
  static String _rango(String inicio, String fin) {
    final a = DateTime.parse(inicio);
    final b = DateTime.parse(fin);
    final primero = a.month == b.month ? '${a.day}' : _dia(inicio);
    return '$primero al ${_dia(fin)}';
  }

  /// "Antes: 3 (1 más)", "Antes: 3,800 kg (302 kg menos)", "Antes: 2 (igual)".
  /// Si antes no hubo nada: "Antes: sin registro".
  static String _antes(double antes, double ahora, {String unidad = ''}) {
    if (antes == 0) return 'Antes: sin registro';
    final diferencia = ahora - antes;
    final cambio = diferencia.abs() < 0.05
        ? 'igual'
        : '${_numero(diferencia.abs())}$unidad ${diferencia > 0 ? 'más' : 'menos'}';
    return 'Antes: ${_numero(antes)}$unidad ($cambio)';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(comparacionProvider).value;
    if (c == null || c.vacia) {
      return const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [_ComidaAlcanza()],
      );
    }
    final textos = Theme.of(context).textTheme;
    final pesoAntes = c.pesoAntes;
    final pesoAhora = c.pesoAhora;
    final pesoDesde = c.pesoDesde;

    String textoPeso() {
      final diferencia = pesoAhora! - pesoAntes!;
      if (diferencia.abs() < 0.05) return 'Peso corporal · igual desde el ${_dia(pesoDesde!)}';
      return 'Peso corporal · ${_numero(diferencia.abs())} kg ${diferencia > 0 ? 'más' : 'menos'} '
          'desde el ${_dia(pesoDesde!)}';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EtiquetaSeccion(c.semanal ? 'Últimos 7 días' : 'Últimos 30 días'),
        const SizedBox(height: Medidas.espacio1),
        Text('Comparado con el ${_rango(c.inicioAntes, c.finAntes)}', style: textos.bodySmall),
        const SizedBox(height: Medidas.espacio3),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TarjetaDato(
                valor: '${c.completos}',
                etiqueta: 'Días completos\n'
                    '${c.completosAntes == 0 ? 'Antes: 0' : _antes(c.completosAntes.toDouble(), c.completos.toDouble())}',
              ),
            ),
            const SizedBox(width: Medidas.espacio3),
            Expanded(
              child: TarjetaDato(
                valor: _numero(c.volumenKg.roundToDouble()),
                unidad: 'kg',
                etiqueta: 'Peso total levantado\n'
                    '${_antes(c.volumenAntesKg.roundToDouble(), c.volumenKg.roundToDouble(), unidad: ' kg')}',
              ),
            ),
          ],
        ),
        if (pesoAntes != null && pesoAhora != null && pesoDesde != null) ...[
          const SizedBox(height: Medidas.espacio3),
          TarjetaDato(valor: _numero(pesoAhora), unidad: 'kg', etiqueta: textoPeso()),
        ],
        if (c.subieron.isNotEmpty) ...[
          const SizedBox(height: Medidas.espacio4),
          const EtiquetaSeccion('Subieron de peso'),
          const SizedBox(height: Medidas.espacio2),
          for (final e in c.subieron) ...[
            Tarjeta(
              child: Row(
                children: [
                  Expanded(child: Text(e.nombre, style: textos.titleMedium, overflow: TextOverflow.ellipsis)),
                  Text(
                    '${_numero(e.antes)} → ${_numero(e.ahora)} kg',
                    style: textos.bodyMedium?.copyWith(fontFeatures: TipografiaEntrenAndo.numerosTabulares),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Medidas.espacio2),
          ],
        ],
        const SizedBox(height: Medidas.espacio5),
        const _ComidaAlcanza(),
        const EtiquetaSeccion('Mensajes'),
        const SizedBox(height: Medidas.espacio3),
      ],
    );
  }
}

/// ¿Tu comida alcanza? (ENT-131): promedio diario contra lo que necesitas.
class _ComidaAlcanza extends ConsumerWidget {
  const _ComidaAlcanza();

  static final _miles = NumberFormat.decimalPattern('es_MX');

  static String _estado(Nivel? nivel, {required bool proteina}) => switch (nivel) {
        Nivel.falta => 'Te falta',
        Nivel.bien => 'Vas bien',
        Nivel.sobra => proteina ? 'Más de lo necesario' : 'Te pasas',
        null => '',
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(comidaAlcanzaProvider).value;
    if (c == null) return const SizedBox.shrink();
    final textos = Theme.of(context).textTheme;
    final n = c.necesidades;
    final hijos = <Widget>[
      const EtiquetaSeccion('¿Tu comida alcanza?'),
      const SizedBox(height: Medidas.espacio1),
      Text(
        c.falta == null
            ? 'Promedio de ${c.diasConRegistro} ${c.diasConRegistro == 1 ? 'día' : 'días'} con comidas '
                '(${c.semanal ? 'últimos 7 días' : 'últimos 30 días'})'
            : 'Compara lo que comes con lo que necesitas',
        style: textos.bodySmall,
      ),
      const SizedBox(height: Medidas.espacio3),
    ];
    if (c.falta != null || n == null) {
      hijos.add(Aviso(c.falta ?? '', icono: Icons.restaurant_outlined));
    } else {
      hijos.addAll([
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TarjetaDato(
                valor: '${c.proteinaDia}',
                unidad: 'g',
                etiqueta: 'Proteína al día · ${_estado(c.proteina, proteina: true)}\n'
                    'Necesitas ${n.proteinaMin} a ${n.proteinaMax} g',
              ),
            ),
            const SizedBox(width: Medidas.espacio3),
            Expanded(
              child: TarjetaDato(
                valor: _miles.format(c.caloriasDia),
                unidad: 'kcal',
                etiqueta: 'Calorías al día · ${_estado(c.calorias, proteina: false)}\n'
                    'Necesitas unas ${_miles.format(n.calorias)}',
              ),
            ),
          ],
        ),
        const SizedBox(height: Medidas.espacio2),
        Text(
          'Es una estimación ${c.paraObjetivo} con tu peso, tus días de entrenamiento y tu objetivo; '
          'no es una dieta. La IA te sugiere con qué completar en tus mensajes.',
          style: textos.bodySmall,
        ),
      ]);
    }
    hijos.add(const SizedBox(height: Medidas.espacio5));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: hijos);
  }
}

class _CuerpoMensaje extends StatelessWidget {
  const _CuerpoMensaje({required this.mensaje});

  final MensajeFormateado mensaje;

  static IconData _icono(TipoSugerencia tipo) => switch (tipo) {
        TipoSugerencia.entrenamiento => Icons.fitness_center_rounded,
        TipoSugerencia.comida => Icons.restaurant_outlined,
        TipoSugerencia.constancia => Icons.event_repeat_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final textos = Theme.of(context).textTheme;
    Widget fila(IconData icono, String texto) => Padding(
          padding: const EdgeInsets.only(top: Medidas.espacio3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icono, size: 20, color: context.colores.tinta2),
              const SizedBox(width: Medidas.espacio3),
              Expanded(child: Text(texto, style: textos.bodyMedium)),
            ],
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(mensaje.titular, style: textos.bodyLarge),
        if (mensaje.logros.isNotEmpty) ...[
          const SizedBox(height: Medidas.espacio5),
          const EtiquetaSeccion('Lo que hiciste bien'),
          for (final logro in mensaje.logros) fila(Icons.check_circle_outline_rounded, logro),
        ],
        if (mensaje.sugerencias.isNotEmpty) ...[
          const SizedBox(height: Medidas.espacio5),
          const EtiquetaSeccion('Para la próxima'),
          for (final s in mensaje.sugerencias) fila(_icono(s.tipo), s.texto),
        ],
      ],
    );
  }
}
