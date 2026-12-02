import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/conectividad/conectividad.dart';
import '../../../core/diseno.dart';
import '../../../core/sync/sincronizacion.dart';
import '../../nube/cliente_supabase.dart';
import '../perfil_repositorio.dart';
import 'estado_primeros_pasos.dart';

/// Pasos de las preguntas, en orden. `equipoCasa` solo aparece si entrena en casa.
enum PasoPrimeros { objetivo, nivel, dias, donde, equipoCasa, medidas, duracion, grasa, lesiones, datos, listo }

/// Convierte 'dd/mm/aaaa' a 'aaaa-mm-dd' (null si no es una fecha real o es
/// del futuro). Es pública para probarla.
String? fechaNacimientoDeTexto(String? texto, {DateTime? hoy}) {
  final partes = (texto ?? '').trim().split(RegExp(r'[/\-.]'));
  if (partes.length != 3) return null;
  final dia = int.tryParse(partes[0]);
  final mes = int.tryParse(partes[1]);
  final anio = int.tryParse(partes[2]);
  if (dia == null || mes == null || anio == null || anio < 1900) return null;
  final fecha = DateTime(anio, mes, dia);
  if (fecha.day != dia || fecha.month != mes || fecha.isAfter(hoy ?? DateTime.now())) return null;
  return '${anio.toString().padLeft(4, '0')}-${mes.toString().padLeft(2, '0')}-${dia.toString().padLeft(2, '0')}';
}

/// Primeros pasos (ENT-126): preguntas rápidas al crear la cuenta, una por
/// pantalla. Se guarda todo junto al final, sin internet. Mientras no
/// termine, la app no deja entrar a otra pantalla (`lib/app.dart`).
class PantallaPrimerosPasos extends ConsumerStatefulWidget {
  const PantallaPrimerosPasos({super.key});

  @override
  ConsumerState<PantallaPrimerosPasos> createState() => _PantallaPrimerosPasosState();
}

class _PantallaPrimerosPasosState extends ConsumerState<PantallaPrimerosPasos> {
  PasoPrimeros _paso = PasoPrimeros.objetivo;
  bool _revisandoNube = true;
  bool _guardando = false;
  String? _error;

  // Respuestas.
  String? _objetivo;
  String? _nivel;
  int? _dias;
  DondeEntrena? _donde;
  final Set<int> _equipoCasa = {};
  int? _minutos;
  String? _sexo;
  final _formulario = GlobalKey<FormState>();
  final _peso = TextEditingController();
  final _estatura = TextEditingController();
  final _grasa = TextEditingController();
  final _lesiones = TextEditingController();
  final _nacimiento = TextEditingController();

  /// Equipo que se ofrece para casa: todo menos las máquinas de gimnasio.
  List<EquipoUsuario>? _equipoParaCasa;

  @override
  void initState() {
    super.initState();
    _revisarNube();
  }

  @override
  void dispose() {
    for (final c in [_peso, _estatura, _grasa, _lesiones, _nacimiento]) {
      c.dispose();
    }
    super.dispose();
  }

  /// En un celular nuevo, el perfil puede estar en la nube y aún no bajar:
  /// con red se sincroniza primero y, si ya existía, se salta Primeros pasos.
  Future<void> _revisarNube() async {
    try {
      if (ClienteSupabase.configurado && ref.read(hayRedProvider)) {
        await ref.read(sincronizacionProvider.notifier).sincronizar();
        await EstadoPrimerosPasos.revisar();
      }
      final repo = await ref.read(perfilRepositorioProvider.future);
      final equipo = await repo?.equipo() ?? const <EquipoUsuario>[];
      if (mounted) {
        setState(() => _equipoParaCasa = [for (final e in equipo) if (e.categoria != 'Máquina') e]);
      }
    } catch (_) {
      // Sin nube o sin red se sigue con las preguntas.
    } finally {
      if (mounted) setState(() => _revisandoNube = false);
    }
  }

  List<PasoPrimeros> get _pasos => [
        for (final p in PasoPrimeros.values)
          if (p != PasoPrimeros.equipoCasa || _donde == DondeEntrena.casa) p,
      ];

  void _ir(PasoPrimeros paso) => setState(() {
        _paso = paso;
        _error = null;
      });

  void _siguiente() {
    final pasos = _pasos;
    final i = pasos.indexOf(_paso);
    if (pasos[i + 1] == PasoPrimeros.listo) {
      _guardar();
    } else {
      _ir(pasos[i + 1]);
    }
  }

  void _anterior() {
    final pasos = _pasos;
    final i = pasos.indexOf(_paso);
    if (i > 0) _ir(pasos[i - 1]);
  }

  /// Elige una opción y pasa a la siguiente pregunta.
  void _elegir(VoidCallback asignar) {
    setState(asignar);
    _siguiente();
  }

  Future<void> _guardar() async {
    setState(() {
      _guardando = true;
      _error = null;
    });
    try {
      final repo = await ref.read(perfilRepositorioProvider.future);
      if (repo == null) throw StateError('sin sesión');
      final notas = _lesiones.text.trim();
      await repo.guardarPrimerosPasos(RespuestasPrimerosPasos(
        objetivo: _objetivo!,
        nivel: _nivel!,
        diasPorSemana: _dias!,
        dondeEntrena: _donde!,
        equipoCasa: _equipoCasa,
        pesoKg: ValidarPerfil.numero(_peso.text)!,
        estaturaCm: ValidarPerfil.numero(_estatura.text)!,
        minutosPorSesion: minutosDeOpcion(_minutos!),
        porcentajeGrasa: _grasa.text.trim().isEmpty ? null : ValidarPerfil.numero(_grasa.text),
        notasLesiones: notas.isEmpty ? null : notas,
        fechaNacimiento: fechaNacimientoDeTexto(_nacimiento.text),
        sexo: _sexo,
      ));
      ref.invalidate(resumenPerfilProvider);
      if (mounted) _ir(PasoPrimeros.listo);
    } catch (_) {
      if (mounted) setState(() => _error = 'No se pudo guardar. Intenta de nuevo.');
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  void _salir(String ruta) {
    EstadoPrimerosPasos.terminar();
    context.go(ruta);
  }

  @override
  Widget build(BuildContext context) {
    if (_revisandoNube) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final pasos = _pasos;
    final numero = pasos.indexOf(_paso) + 1;
    final total = pasos.length - 1; // "listo" no cuenta como pregunta
    final error = _error;
    return Scaffold(
      body: Form(
        key: _formulario,
        child: ContenidoPantalla(
          children: [
            if (_paso != PasoPrimeros.listo) ...[
              Row(
                children: [
                  if (numero > 1)
                    BotonCircular(icono: Icons.arrow_back_rounded, descripcion: 'Pregunta anterior', alPresionar: _anterior)
                  else
                    const SizedBox(height: Medidas.toqueMinimo),
                  const SizedBox(width: Medidas.espacio4),
                  Expanded(
                    child: BarraProgreso(
                      valor: (numero - 1) / total,
                      descripcion: 'Pregunta $numero de $total',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Medidas.espacio5),
            ],
            ..._contenido(context, numero, total),
            if (error != null) ...[
              const SizedBox(height: Medidas.espacio4),
              Aviso(error, icono: Icons.error_outline_rounded),
            ],
          ],
        ),
      ),
    );
  }

  Widget _encabezado(int numero, int total, String titulo, {String? subtitulo, bool opcional = false}) =>
      EncabezadoPantalla(
        etiqueta: 'Primeros pasos · ${opcional ? 'opcional' : '$numero de $total'}',
        titulo: titulo,
        subtitulo: subtitulo,
        estiloTitulo: Theme.of(context).textTheme.headlineMedium,
      );

  List<Widget> _opciones<T>(Map<T, String> opciones, T? actual, ValueChanged<T> alElegir) => [
        for (final o in opciones.entries) ...[
          FilaOpcion(
            titulo: o.value,
            seleccionada: o.key == actual,
            alTocar: () => _elegir(() => alElegir(o.key)),
          ),
          const SizedBox(height: Medidas.espacio2),
        ],
      ];

  Widget _botones({required VoidCallback? siguiente, VoidCallback? omitir}) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: Medidas.espacio5),
          BotonPrincipal(
            texto: _pasos[_pasos.indexOf(_paso) + 1] == PasoPrimeros.listo ? 'Terminar' : 'Siguiente',
            icono: Icons.arrow_forward_rounded,
            alPresionar: _guardando ? null : siguiente,
          ),
          if (omitir != null) ...[
            const SizedBox(height: Medidas.espacio2),
            BotonTexto(texto: 'Omitir', anchoCompleto: true, alPresionar: _guardando ? null : omitir),
          ],
        ],
      );

  void _validarYSeguir() {
    if (_formulario.currentState?.validate() ?? false) _siguiente();
  }

  List<Widget> _contenido(BuildContext context, int n, int t) {
    switch (_paso) {
      case PasoPrimeros.objetivo:
        return [
          _encabezado(n, t, '¿Qué quieres lograr?', subtitulo: 'Con esto la IA arma tu rutina.'),
          const SizedBox(height: Medidas.espacio5),
          ..._opciones(objetivosPerfil, _objetivo, (v) => _objetivo = v),
        ];
      case PasoPrimeros.nivel:
        return [
          _encabezado(n, t, '¿Cuánta experiencia tienes?'),
          const SizedBox(height: Medidas.espacio5),
          ..._opciones(nivelesPerfil, _nivel, (v) => _nivel = v),
        ];
      case PasoPrimeros.dias:
        return [
          _encabezado(n, t, '¿Cuántos días a la semana?'),
          const SizedBox(height: Medidas.espacio5),
          ..._opciones({for (var d = 1; d <= 7; d++) d: d == 1 ? '1 día' : '$d días'}, _dias, (v) => _dias = v),
        ];
      case PasoPrimeros.donde:
        return [
          _encabezado(n, t, '¿Dónde entrenas?'),
          const SizedBox(height: Medidas.espacio5),
          ..._opciones(
            const {
              DondeEntrena.gimnasio: 'En el gimnasio',
              DondeEntrena.casa: 'En casa',
              DondeEntrena.ambos: 'En los dos',
            },
            _donde,
            (v) => _donde = v,
          ),
        ];
      case PasoPrimeros.equipoCasa:
        final equipo = _equipoParaCasa ?? const <EquipoUsuario>[];
        return [
          _encabezado(n, t, '¿Qué tienes en casa?', subtitulo: 'Los ejercicios con tu peso corporal siempre cuentan.'),
          const SizedBox(height: Medidas.espacio4),
          Tarjeta(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Column(
              children: [
                for (final e in equipo)
                  Casilla(
                    valor: _equipoCasa.contains(e.idEquipo),
                    alCambiar: (v) => setState(() => v ? _equipoCasa.add(e.idEquipo) : _equipoCasa.remove(e.idEquipo)),
                    etiqueta: Text(e.nombre),
                  ),
              ],
            ),
          ),
          _botones(siguiente: _siguiente),
        ];
      case PasoPrimeros.medidas:
        const decimal = TextInputType.numberWithOptions(decimal: true);
        return [
          _encabezado(n, t, 'Tu peso y tu estatura'),
          const SizedBox(height: Medidas.espacio5),
          CampoTexto(etiqueta: 'Peso (kg)', controlador: _peso, pista: 'Por ejemplo: 70', teclado: decimal, accionTeclado: TextInputAction.next, validar: ValidarPerfil.pesoKg),
          const SizedBox(height: Medidas.espacio4),
          CampoTexto(etiqueta: 'Estatura (cm)', controlador: _estatura, pista: 'Por ejemplo: 170', teclado: decimal, accionTeclado: TextInputAction.done, validar: ValidarPerfil.estaturaCm, alEnviar: (_) => _validarYSeguir()),
          _botones(siguiente: _validarYSeguir),
        ];
      case PasoPrimeros.duracion:
        return [
          _encabezado(n, t, '¿Cuánto dura tu sesión?', subtitulo: 'La rutina se arma para que quepa en ese tiempo.'),
          const SizedBox(height: Medidas.espacio5),
          ..._opciones(duracionesSesion, _minutos, (v) => _minutos = v),
        ];
      case PasoPrimeros.grasa:
        return [
          _encabezado(n, t, 'Tu porcentaje de grasa', subtitulo: 'Si no lo sabes, omítelo.', opcional: true),
          const SizedBox(height: Medidas.espacio5),
          CampoTexto(etiqueta: 'Grasa (%)', controlador: _grasa, pista: 'Por ejemplo: 18', teclado: const TextInputType.numberWithOptions(decimal: true), validar: ValidarPerfil.porcentajeGrasa),
          _botones(siguiente: _validarYSeguir, omitir: () {
            _grasa.clear();
            _siguiente();
          }),
        ];
      case PasoPrimeros.lesiones:
        return [
          _encabezado(n, t, '¿Alguna lesión o molestia?', subtitulo: 'Así la rutina la cuida.', opcional: true),
          const SizedBox(height: Medidas.espacio5),
          CampoTexto(etiqueta: 'Lesiones o molestias', controlador: _lesiones, pista: 'Por ejemplo: dolor en la rodilla derecha', maxLineas: 3),
          _botones(siguiente: _siguiente, omitir: () {
            _lesiones.clear();
            _siguiente();
          }),
        ];
      case PasoPrimeros.datos:
        return [
          _encabezado(n, t, 'Un poco más de ti', opcional: true),
          const SizedBox(height: Medidas.espacio5),
          CampoTexto(
            etiqueta: 'Fecha de nacimiento',
            controlador: _nacimiento,
            pista: 'dd/mm/aaaa',
            // Solo números: las diagonales se ponen solas (15082004 → 15/08/2004).
            teclado: TextInputType.number,
            formateadores: [FormatoFechaEscrita()],
            validar: (t) => (t ?? '').trim().isEmpty || fechaNacimientoDeTexto(t) != null
                ? null
                : 'Revisa la fecha: día, mes y año (por ejemplo 15/08/2004).',
          ),
          const SizedBox(height: Medidas.espacio4),
          const EtiquetaSeccion('Sexo'),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: Medidas.espacio2,
              runSpacing: Medidas.espacio2,
              children: [
                for (final s in sexosUsuario.entries)
                  BotonChico(
                    texto: s.value,
                    icono: _sexo == s.key ? Icons.check_rounded : null,
                    nivel: _sexo == s.key ? 3 : 1,
                    alPresionar: () => setState(() => _sexo = _sexo == s.key ? null : s.key),
                  ),
              ],
            ),
          ),
          _botones(siguiente: _validarYSeguir, omitir: () {
            _nacimiento.clear();
            setState(() => _sexo = null);
            _siguiente();
          }),
        ];
      case PasoPrimeros.listo:
        return [
          const EncabezadoPantalla(
            etiqueta: 'Primeros pasos',
            titulo: '¡Listo!',
            subtitulo: 'Guardamos tus datos. Puedes cambiarlos cuando quieras en Perfil.',
          ),
          const SizedBox(height: Medidas.espacio6),
          BotonPrincipal(
            texto: 'Generar mi rutina con IA',
            icono: Icons.auto_awesome_outlined,
            grande: true,
            alPresionar: () => _salir('/perfil/ciclos/ia'),
          ),
          const SizedBox(height: Medidas.espacio2),
          BotonSecundario(texto: 'La armo yo', icono: Icons.edit_outlined, alPresionar: () => _salir('/hoy')),
        ];
    }
  }
}
