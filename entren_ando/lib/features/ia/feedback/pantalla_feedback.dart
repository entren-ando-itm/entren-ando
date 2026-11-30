import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/conectividad/boton_con_red.dart';
import '../../../core/diseno.dart';
import '../../../core/sync/sincronizacion.dart';
import 'feedback_repositorio.dart';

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
            'Analiza tus entrenamientos hasta hoy. Puedes generar hasta 3 al día.',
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
              feedback.mensaje,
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
        Text(feedback.mensaje, style: textos.bodyLarge),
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
