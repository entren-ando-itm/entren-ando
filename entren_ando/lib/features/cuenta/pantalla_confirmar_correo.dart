import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/conectividad/conectividad.dart';
import '../../core/diseno.dart';
import 'cuenta_repositorio.dart';
import 'pantalla_inicio_sesion.dart';
import 'sesion_cuenta.dart';

/// Lo que necesita "Confirma tu correo": se manda como `extra` de go_router
/// para no poner el correo en la ruta.
class DatosConfirmacion {
  const DatosConfirmacion({required this.correo, this.codigoRecienEnviado = false, this.aviso});

  final String correo;

  /// true si Supabase acaba de mandar el código (al crear la cuenta): entonces
  /// "Reenviar código" espera 60 s. Si viene de iniciar sesión, se puede pedir ya.
  final bool codigoRecienEnviado;

  /// Mensaje que se muestra arriba al abrir la pantalla.
  final String? aviso;
}

/// Abre "Confirma tu correo" con lo que devolvió [Cuenta] (ENT-122).
void irAConfirmarCorreo(BuildContext context, ResultadoCuenta resultado, {required bool recienEnviado}) {
  final correo = resultado.correoPorConfirmar;
  if (correo == null) return;
  context.go(
    '/confirmar-correo',
    extra: DatosConfirmacion(correo: correo, codigoRecienEnviado: recienEnviado, aviso: resultado.aviso),
  );
}

/// Confirma tu correo (ENT-122). Se arma con las piezas del inicio de sesión
/// (docs/pantallas/01_inicio_sesion.png). Con el código correcto Supabase abre
/// la sesión y go_router manda solo a la app.
class PantallaConfirmarCorreo extends ConsumerStatefulWidget {
  const PantallaConfirmarCorreo({super.key, required this.datos});

  final DatosConfirmacion datos;

  @override
  ConsumerState<PantallaConfirmarCorreo> createState() => _PantallaConfirmarCorreoState();
}

class _PantallaConfirmarCorreoState extends ConsumerState<PantallaConfirmarCorreo> {
  final _formulario = GlobalKey<FormState>();
  final _codigo = TextEditingController();
  bool _cargando = false;
  String? _error;
  late String? _aviso = widget.datos.aviso;
  int _segundos = 0;
  Timer? _reloj;

  @override
  void initState() {
    super.initState();
    if (widget.datos.codigoRecienEnviado) _empezarEspera();
  }

  @override
  void dispose() {
    _reloj?.cancel();
    _codigo.dispose();
    super.dispose();
  }

  void _empezarEspera() {
    _reloj?.cancel();
    _segundos = Cuenta.esperaReenvio.inSeconds;
    _reloj = Timer.periodic(const Duration(seconds: 1), (reloj) {
      if (!mounted) return reloj.cancel();
      setState(() => _segundos--);
      if (_segundos <= 0) reloj.cancel();
    });
  }

  Future<void> _confirmar() async {
    if (_cargando || !(_formulario.currentState?.validate() ?? false)) return;
    setState(() {
      _cargando = true;
      _error = null;
      _aviso = null;
    });
    final resultado = await Cuenta.confirmarCorreo(widget.datos.correo, _codigo.text);
    if (!mounted) return;
    setState(() {
      _cargando = false;
      _error = resultado.error;
    });
  }

  Future<void> _reenviar() async {
    if (_cargando || _segundos > 0) return;
    setState(() {
      _cargando = true;
      _error = null;
      _aviso = null;
    });
    final resultado = await Cuenta.reenviarCodigo(widget.datos.correo);
    if (!mounted) return;
    setState(() {
      _cargando = false;
      _error = resultado.error;
      _aviso = resultado.aviso;
      if (resultado.bien) _empezarEspera();
    });
  }

  @override
  Widget build(BuildContext context) {
    final hayRed = ref.watch(hayRedProvider);
    final error = _error;
    final aviso = _aviso;
    final textoReenviar = _segundos > 0 ? 'Reenviar código en $_segundos s' : 'Reenviar código';

    return Scaffold(
      body: Form(
        key: _formulario,
        child: AutofillGroup(
          child: ContenidoPantalla(
            arriba: Medidas.espacio6 * 2,
            children: [
              EncabezadoPantalla(
                etiqueta: 'Entren-Ando',
                titulo: 'Confirma tu correo',
                subtitulo: 'Escribe el código de ${ValidarCuenta.largoCodigo} números que enviamos a '
                    '${widget.datos.correo}.',
              ),
              const SizedBox(height: Medidas.espacio6),
              CampoTexto(
                etiqueta: 'Código',
                pista: '${ValidarCuenta.largoCodigo} números',
                controlador: _codigo,
                teclado: TextInputType.number,
                accionTeclado: TextInputAction.done,
                validar: ValidarCuenta.codigo,
                alEnviar: (_) => hayRed ? _confirmar() : null,
                autocompletar: const [AutofillHints.oneTimeCode],
                habilitado: !_cargando,
              ),
              if (error != null) ...[
                const SizedBox(height: Medidas.espacio4),
                Aviso(error, icono: Icons.error_outline_rounded),
              ],
              if (aviso != null) ...[
                const SizedBox(height: Medidas.espacio4),
                Aviso(aviso, icono: Icons.mark_email_read_outlined),
              ],
              const SizedBox(height: Medidas.espacio5),
              BotonPrincipal(
                texto: _cargando ? 'Confirmando…' : 'Confirmar',
                grande: true,
                alPresionar: hayRed && !_cargando ? _confirmar : null,
              ),
              if (!hayRed) ...[
                const SizedBox(height: Medidas.espacio4),
                const Aviso.sinRed(MensajesCuenta.sinRedCodigo),
              ],
              const SizedBox(height: Medidas.espacio4),
              BotonTexto(
                texto: textoReenviar,
                icono: Icons.refresh_rounded,
                anchoCompleto: true,
                alPresionar: hayRed && !_cargando && _segundos <= 0 ? _reenviar : null,
              ),
              BotonTexto(
                texto: 'Usar otro correo',
                anchoCompleto: true,
                alPresionar: _cargando ? null : () => context.go('/entrar'),
              ),
              const SizedBox(height: Medidas.espacio5),
              const NotaCifrado(),
            ],
          ),
        ),
      ),
    );
  }
}
