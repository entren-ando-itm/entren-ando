# features/cuenta

Dueño: Pablo. Historias: ENT-41 (registro e inicio de sesión), ENT-42 (aviso de privacidad),
ENT-43 (ajustes y cerrar sesión), ENT-51 (eliminar mi cuenta y mis datos) y ENT-52 (Premium simulado).

Cuando exista el inicio de sesión, `usuarioActualIdProvider` (lib/core/db/usuario_actual.dart)
debe devolver el id del usuario que entró. Las demás pantallas ya lo usan.

La pantalla `/perfil/premium` (ENT-94) muestra el catálogo local incluso sin red. En debug
permite activar la prueba con la sesión de Supabase de esa cuenta. Al recibir la confirmación,
actualiza el plan local y refresca las pantallas que consultan los límites. Consulta el
[contrato de activación](../../../../supabase/functions/premium-prueba/LEEME.md).

## Confirmar el correo con código (ENT-122)

Con "Confirm email" encendido en Supabase, crear cuenta o entrar con un correo sin confirmar
devuelve `ResultadoCuenta.confirmar(correo)` y la pantalla abre `/confirmar-correo` con
`irAConfirmarCorreo` (el correo va como `extra`, no en la ruta). Ahí `Cuenta.confirmarCorreo`
revisa el código de 6 números y abre la sesión; `Cuenta.reenviarCodigo` manda otro (60 s entre
envíos). La plantilla "Confirm signup" de Supabase debe usar `{{ .Token }}`.
