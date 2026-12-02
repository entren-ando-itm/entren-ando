import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/conectividad/boton_con_red.dart';
import '../../core/db/usuario_actual.dart';
import '../../core/diseno.dart';
import 'comidas_repositorio.dart';
import 'escaneo_comida.dart';
import 'hoja_comida.dart';

/// Qué hacer al cerrar la hoja de escaneo sin resultado.
enum _Siguiente { aMano, premium }

/// "Escanear con cámara" (ENT-110 y ENT-111): abre la hoja para tomar la foto
/// y, si la IA responde, la vista para corregir y guardar. Si ya se usaron
/// los escaneos de hoy, la hoja lo dice antes de abrir la cámara y ofrece el
/// registro manual o Premium (RN-02).
Future<void> escanearComida(BuildContext context, WidgetRef ref) async {
  CuotaEscaneos? cuota;
  try {
    cuota = await ref.read(cuotaEscaneosProvider.future);
  } catch (_) {
    // Si no se puede leer, el servidor decide.
  }
  if (!context.mounted) return;
  final resultado = await mostrarHojaInferior<Object>(
    context: context,
    constructor: (_) => HojaEscaneo(limiteAlcanzado: cuota?.agotada ?? false),
  );
  if (!context.mounted) return;
  switch (resultado) {
    case ResultadoEscaneo escaneo:
      await mostrarHojaComida(context, escaneo: escaneo);
    case _Siguiente.aMano:
      await mostrarHojaComida(context);
    case _Siguiente.premium:
      await context.push('/perfil/premium');
      ref.invalidate(cuotaEscaneosProvider);
  }
}

class HojaEscaneo extends ConsumerStatefulWidget {
  const HojaEscaneo({super.key, this.limiteAlcanzado = false});

  /// Ya se usaron los escaneos de hoy (según el celular).
  final bool limiteAlcanzado;

  @override
  ConsumerState<HojaEscaneo> createState() => _HojaEscaneoState();
}

class _HojaEscaneoState extends ConsumerState<HojaEscaneo> {
  final _nota = TextEditingController();
  bool _analizando = false;
  ErrorEscaneo? _error;

  @override
  void initState() {
    super.initState();
    if (widget.limiteAlcanzado) {
      _error = const ErrorEscaneo(MensajesEscaneo.limite, tipo: TipoErrorEscaneo.limite);
    }
  }

  @override
  void dispose() {
    _nota.dispose();
    super.dispose();
  }

  Future<void> _tomarFoto() async {
    setState(() => _error = null);
    try {
      final foto = await FotoComida.tomar();
      if (foto == null || !mounted) return;
      setState(() => _analizando = true);
      final resultado = await ref.read(servicioEscaneoProvider).escanear(foto, texto: _nota.text);
      if (!mounted) return;
      // El servidor ya lo contó: se anota en el celular para el contador.
      final idUsuario = ref.read(usuarioActualIdProvider);
      if (idUsuario != null) {
        try {
          final repositorio = await ref.read(comidasRepositorioProvider.future);
          await repositorio.anotarEscaneo(idUsuario, resultado.idSolicitud);
        } catch (_) {
          // El contador se corrige solo al sincronizar.
        }
      }
      if (!mounted) return;
      ref.invalidate(cuotaEscaneosProvider);
      Navigator.pop(context, resultado);
    } on PlatformException {
      _mostrarError(const ErrorEscaneo('No se pudo abrir la cámara. Revisa el permiso de la cámara.'));
    } on ErrorEscaneo catch (e) {
      if (!mounted) return;
      if (e.tipo == TipoErrorEscaneo.limite) ref.invalidate(cuotaEscaneosProvider);
      _mostrarError(e);
    } catch (_) {
      _mostrarError(const ErrorEscaneo(MensajesEscaneo.generico));
    }
  }

  void _mostrarError(ErrorEscaneo error) {
    if (!mounted) return;
    setState(() {
      _analizando = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    final limite = error?.tipo == TipoErrorEscaneo.limite;
    final textos = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EncabezadoHoja(
          titulo: 'Escanear comida',
          subtitulo: limite
              ? 'Por hoy ya no quedan escaneos con IA'
              : 'Toma una foto del platillo completo; la IA calcula calorías y macros',
        ),
        const SizedBox(height: 20),
        if (!limite) ...[
          CampoTexto(
            etiqueta: 'Algo que deba saber la IA (opcional)',
            pista: 'Con tortillas de harina',
            controlador: _nota,
            habilitado: !_analizando,
            accionTeclado: TextInputAction.done,
          ),
          const SizedBox(height: Medidas.espacio3),
          Text(
            'La foto se manda comprimida y no se guarda en ningún lado.',
            style: textos.bodySmall,
          ),
        ],
        if (error != null) ...[
          const SizedBox(height: Medidas.espacio4),
          Aviso(
            error.mensaje,
            icono: limite ? Icons.photo_camera_outlined : Icons.error_outline_rounded,
          ),
        ],
        const SizedBox(height: Medidas.espacio5),
        if (limite) ...[
          BotonPrincipal(
            texto: 'Registrar a mano',
            icono: Icons.edit_outlined,
            alPresionar: () => Navigator.pop(context, _Siguiente.aMano),
          ),
          const SizedBox(height: Medidas.espacio3),
          BotonSecundario(
            texto: 'Ver Premium',
            icono: Icons.workspace_premium_outlined,
            alPresionar: () => Navigator.pop(context, _Siguiente.premium),
          ),
        ] else ...[
          BotonConRed(
            alPresionar: _analizando ? null : _tomarFoto,
            boton: (alPresionar) => BotonPrincipal(
              texto: _analizando
                  ? 'Analizando…'
                  : error?.tipo == TipoErrorEscaneo.noEsComida
                      ? 'Tomar otra foto'
                      : 'Tomar foto',
              icono: Icons.photo_camera_outlined,
              alPresionar: alPresionar,
            ),
            avisoSinRed: 'Sin conexión. El escaneo con IA vuelve cuando tengas red; mientras, regístrala a mano.',
          ),
          if (_analizando) ...[
            const SizedBox(height: Medidas.espacio2),
            Text(
              'Puede tardar hasta 20 segundos.',
              style: textos.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
          if (error != null && !_analizando)
            BotonTexto(
              texto: 'Registrar a mano',
              icono: Icons.edit_outlined,
              anchoCompleto: true,
              alPresionar: () => Navigator.pop(context, _Siguiente.aMano),
            ),
        ],
        BotonTexto(
          texto: 'Cancelar',
          anchoCompleto: true,
          alPresionar: _analizando ? null : () => Navigator.pop(context),
        ),
      ],
    );
  }
}
