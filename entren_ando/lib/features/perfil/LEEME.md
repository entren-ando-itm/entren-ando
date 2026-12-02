# features/perfil

Dueño: Axel. Historia: ENT-18 (datos biométricos, objetivos y equipo).

`pantalla_perfil.dart` es la pantalla inicial del proyecto base. En modo debug trae el botón
"Reiniciar datos de prueba" y "Ver componentes del diseño", que sirven a todo el equipo: no
los quites. El selector de Tema (claro u oscuro) usa `modoTemaProvider` de lib/core/tema.

## Primeros pasos (ENT-126)

`primeros_pasos/` tiene el cuestionario que sale después de crear la cuenta: una pregunta por
pantalla (objetivo, nivel, días, dónde entrenas, equipo de casa, peso y estatura, duración y los
opcionales). Nada se guarda hasta "Terminar"; entonces `PerfilRepositorio.guardarPrimerosPasos`
escribe perfil, medición, equipo y datos del usuario en una sola transacción.

`EstadoPrimerosPasos` (se inicia en `main.dart`) mantiene `primerosPasosPendiente`: es verdadero
si hay sesión, no es el demo y no existe `perfil_entrenamiento`. Con eso la redirección de
`app.dart` solo deja estar en `/primeros-pasos`. La duración de la sesión
(`minutos_por_sesion`) también se edita en Perfil → Objetivo y nivel y se manda a la IA.
