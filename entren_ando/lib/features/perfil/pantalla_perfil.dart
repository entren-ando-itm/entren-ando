import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/db/base_datos.dart';
import '../../core/db/datos_prueba.dart';
import '../../core/db/usuario_actual.dart';
import '../../core/diseno.dart';
import '../nube/indicador_sync.dart';
import '../ia/feedback/feedback_repositorio.dart';
import 'perfil_repositorio.dart';

/// Pestaña Perfil (módulo perfil).
///
/// Pantalla inicial del proyecto base: la cuenta, el perfil y la última
/// medición desde la base local, con el selector de tema claro/oscuro. La
/// edición la hace ENT-18 y el resto de los ajustes de la cuenta ENT-43.
class PantallaPerfil extends ConsumerWidget {
  const PantallaPerfil({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final resumen = ref.watch(resumenPerfilProvider);
    final modo = ref.watch(modoTemaProvider);
    final sinLeer = ref.watch(feedbacksSinLeerProvider).value ?? 0;
    // Reiniciar borra la base del celular: solo tiene sentido con el demo.
    final esDemo = ref.watch(sesionActualProvider)?.esDemo ?? false;
    final oscuro = modo == ThemeMode.dark ||
        (modo == ThemeMode.system && Theme.of(context).brightness == Brightness.dark);

    return Scaffold(
      body: resumen.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => MensajeCentrado(
          'No se pudo leer la base local.\n$error',
          icono: Icons.error_outline_rounded,
        ),
        data: (perfil) {
          if (perfil == null) {
            return const MensajeCentrado('Inicia sesión para ver tu perfil.');
          }
          final colores = context.colores;
          final textos = Theme.of(context).textTheme;
          final diasPorSemana = perfil.diasPorSemana;
          final detalles = [
            objetivosPerfil[perfil.objetivo],
            nivelesPerfil[perfil.nivel],
            if (diasPorSemana != null) '$diasPorSemana días por semana',
          ].whereType<String>().join(' · ');
          final fechaMedicion = DateTime.tryParse(perfil.fechaMedicion ?? '');

          return ContenidoPantalla(
            children: [
              Row(
                children: [
                  AvatarIniciales(perfil.nombre),
                  const SizedBox(width: Medidas.espacio4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(perfil.nombre, style: textos.headlineSmall),
                        const SizedBox(height: Medidas.espacio1),
                        Text(
                          perfil.correo,
                          style: textos.bodyMedium?.copyWith(fontSize: 14, color: colores.tinta2),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Medidas.espacio4),
              Align(
                alignment: Alignment.centerLeft,
                child: Pastilla('Plan ${perfil.plan}', resaltada: true),
              ),
              if (detalles.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: Medidas.espacio2),
                  child: Text(detalles, style: textos.bodyMedium?.copyWith(color: colores.tinta2)),
                ),
              const SizedBox(height: Medidas.espacio4),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: _dato(perfil.pesoKg, 'kg', 'Peso')),
                    const SizedBox(width: 10),
                    Expanded(child: _dato(perfil.estaturaCm, 'cm', 'Estatura')),
                    const SizedBox(width: 10),
                    Expanded(child: _dato(perfil.porcentajeGrasa, '%', 'Grasa')),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: Medidas.espacio2),
                child: Text(
                  fechaMedicion == null
                      ? 'Sin mediciones'
                      : 'Medido el ${DateFormat("d 'de' MMMM", 'es').format(fechaMedicion)}',
                  style: textos.bodySmall,
                ),
              ),
              const SizedBox(height: Medidas.espacio5),
              const EtiquetaSeccion('Entrenamiento'),
              const SizedBox(height: 10),
              GrupoFilas(
                filas: [
                  FilaAjuste(
                    titulo: 'Mis ciclos',
                    icono: Icons.calendar_view_week_rounded,
                    alTocar: () => context.push('/perfil/ciclos'),
                  ),
                  FilaAjuste(
                    titulo: 'Objetivo y nivel',
                    icono: Icons.flag_outlined,
                    alTocar: () => context.push('/perfil/editar'),
                  ),
                  FilaAjuste(
                    titulo: 'Mediciones',
                    icono: Icons.monitor_weight_outlined,
                    alTocar: () => context.push('/perfil/mediciones'),
                  ),
                  FilaAjuste(
                    titulo: 'Mi equipo',
                    icono: Icons.fitness_center_rounded,
                    alTocar: () => context.push('/perfil/equipo'),
                  ),
                  // ENT-69: mensajes de feedback de la IA, con cuántos faltan por leer.
                  FilaAjuste(
                    titulo: 'Mensajes de la IA',
                    icono: Icons.auto_awesome_outlined,
                    fin: sinLeer > 0 ? Pastilla('$sinLeer sin leer', resaltada: true, chica: true) : null,
                    mostrarFlecha: true,
                    alTocar: () => context.push('/perfil/feedback'),
                  ),
                  FilaAjuste(
                    titulo: 'Catálogo de ejercicios',
                    icono: Icons.menu_book_outlined,
                    alTocar: () => context.push('/perfil/catalogo'),
                  ),
                ],
              ),
              const SizedBox(height: Medidas.espacio5),
              const EtiquetaSeccion('Ajustes'),
              const SizedBox(height: 10),
              GrupoFilas(
                filas: [
                  // ENT-54 (Ángel): estado del respaldo y "Sincronizar ahora".
                  FilaAjuste(
                    titulo: 'Respaldo en la nube',
                    icono: Icons.cloud_outlined,
                    fin: const IconoSincronizacion(),
                    mostrarFlecha: true,
                    alTocar: () => context.push('/perfil/respaldo'),
                  ),
                  FilaAjuste(
                    titulo: 'Tema',
                    fin: SelectorSegmentos<ThemeMode>(
                      opciones: const [
                        OpcionSegmento(valor: ThemeMode.light, texto: 'Claro'),
                        OpcionSegmento(valor: ThemeMode.dark, texto: 'Oscuro'),
                      ],
                      valor: oscuro ? ThemeMode.dark : ThemeMode.light,
                      alCambiar: (nuevo) => ref.read(modoTemaProvider.notifier).cambiar(nuevo),
                    ),
                  ),
                  FilaAjuste(
                    titulo: 'Premium',
                    icono: Icons.workspace_premium_outlined,
                    alTocar: () => context.push('/perfil/premium'),
                  ),
                  // ENT-43 (Pablo): cuenta, aviso de privacidad y cerrar sesión.
                  FilaAjuste(
                    titulo: 'Cuenta y privacidad',
                    icono: Icons.person_outline_rounded,
                    alTocar: () => context.push('/perfil/cuenta'),
                  ),
                ],
              ),
              if (kDebugMode) ...[
                const SizedBox(height: Medidas.espacio5),
                const EtiquetaSeccion('Modo de prueba'),
                const SizedBox(height: 10),
                Tarjeta(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        esDemo
                            ? 'Estás usando el usuario demo (${DatosPrueba.correoDemo}). '
                                'Reiniciar borra la base del emulador y la crea de nuevo '
                                'con datos de prueba con fechas de hoy.'
                            : 'Reiniciar los datos de prueba solo está disponible con el usuario '
                                'demo: con una cuenta real borraría tus datos del celular.',
                        style: textos.bodyMedium,
                      ),
                      const SizedBox(height: 14),
                      BotonSecundario(
                        texto: 'Reiniciar datos de prueba',
                        nivel: 2,
                        alPresionar: esDemo
                            ? () async {
                                await BaseDatos.reiniciarDatosPrueba();
                                ref.invalidate(baseDatosProvider);
                              }
                            : null,
                      ),
                      const SizedBox(height: Medidas.espacio2),
                      BotonTexto(
                        texto: 'Ver componentes del diseño',
                        icono: Icons.palette_outlined,
                        anchoCompleto: true,
                        alPresionar: () => context.push('/perfil/componentes'),
                      ),
                      BotonTexto(
                        texto: 'Nube y sincronización',
                        icono: Icons.cloud_outlined,
                        anchoCompleto: true,
                        alPresionar: () => context.push('/perfil/nube'),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  static Widget _dato(double? valor, String unidad, String etiqueta) {
    if (valor == null) return TarjetaDato(valor: '—', etiqueta: etiqueta);
    final texto = valor % 1 == 0 ? valor.toStringAsFixed(0) : valor.toStringAsFixed(1);
    return TarjetaDato(valor: texto, unidad: unidad, etiqueta: etiqueta);
  }
}
