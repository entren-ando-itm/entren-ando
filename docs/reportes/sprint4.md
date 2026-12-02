# Reporte del Sprint 4 y cierre del proyecto · Feedback y entrega

**Proyecto:** Entren-Ando · Ingeniería de Software, Tecnológico de Morelia
**Sprint:** 4 de 4 · del lunes 30 de noviembre al domingo 6 de diciembre de 2026 · entrega a Pablo
el lunes 7 de diciembre para el PDF final (ENT-63)
**Scrum Master:** Ángel Pedraza Contreras · **Product Owner:** Pablo Gallegos
**Corte:** martes 1 de diciembre de 2026 (día 2 del sprint). Datos tomados del tablero de Jira y de
GitHub ese día. Se actualiza al cierre del sprint.

---

## 1. Objetivo del sprint

> Toda la ERS funcionando: escaneo de comida, feedback de la IA, override con bloqueo de 30 días,
> pruebas y entrega del APK y el PDF.

**¿Se cumplió?** Todavía no (día 2). Al corte, el escaneo de comida y el feedback de la IA ya están
en revisión; el override y el resumen del mes van en curso. La prueba integral, el APK y el PDF
quedan para el final de la semana.

## 2. Historias del sprint

| Clave | Historia | Responsable | Puntos | Estado en Jira al corte | Evidencia |
| --- | --- | --- | --- | --- | --- |
| ENT-61 | Prueba integral de la ERS | Pablo | 2 | Por hacer | — |
| ENT-62 | APK de entrega firmado | Pablo | 2 | Por hacer | — |
| ENT-63 | Documento final en PDF con reporte de sprints | Pablo | 3 | Por hacer | — |
| ENT-64 | Video demo (opcional) | Pablo | 0 | Por hacer | — |
| ENT-65 | Escaneo de comida con IA y límite de 3 por día | Ángel (app) y Pablo (función) | 5 | En revisión | PR #41 (app) y PR #37 (función) |
| ENT-66 | Notificación cuando llega un feedback nuevo | Axel | 2 | En revisión | PR #40 |
| ENT-67 | Reporte del Sprint 4 y cierre | Ángel | 0 | En revisión | este documento |
| ENT-68 | Feedback periódico de la IA | Pablo | 5 | En revisión | PR #33 (unido) |
| ENT-69 | Pantalla de mensajes de feedback | Pablo | 2 | En revisión | PR #35 (unido) |
| ENT-70 | Override de días grises con bloqueo de 30 días | Paola | 4 | En curso | PR #30 |
| ENT-71 | Resumen de progreso del mes | Paola | 3 | En curso | PR #31 |
| ENT-121 | Terminar ejercicios rápido y editarlos después | Pablo | 3 | Hecho | — |
| ENT-122 | Confirmar el correo con un código de 6 dígitos | Axel | 2 | En revisión | PR #39 |
| ENT-126 | Primeros pasos al crear la cuenta | Axel | 3 | En revisión | PR #36 |
| ENT-129 | La función generar-rutina revisa el plan en el servidor | Pablo | 1 | Por hacer | PR #32 (unido) |
| ENT-131 | ¿Tu comida alcanza? Proteína y calorías contra tu objetivo | Pablo | 2 | Por hacer | PR #38 |

**Resumen (16 tarjetas, 39 puntos):**

| Estado en Jira | Tarjetas | Puntos |
| --- | --- | --- |
| Hecho | 1 | 3 |
| En revisión | 7 (ENT-65, 66, 67, 68, 69, 122, 126) | 19 |
| En curso | 2 (ENT-70, ENT-71) | 7 |
| Por hacer | 6 | 10 |

ENT-68, ENT-69 y ENT-129 ya tienen su PR unido en GitHub, pero en Jira siguen sin pasar a Hecho.

### Lo de Ángel en este sprint

* **ENT-65 · Escaneo de comida con IA (PR #41).** En la pestaña Comidas, "Escanear con cámara"
  toma la foto, la comprime a menos de 1 MB y la manda a la función `escanear-comida` (PR #37,
  Pablo). La foto no se guarda. La IA devuelve descripción, calorías y macros; se corrigen antes de
  guardar y la comida queda con `origen = 'ia'`. Debajo se ve "Escaneos con IA hoy: 1 de 3 · plan
  Gratuito". Con el límite alcanzado se ofrece el registro manual o Premium, y sin red el botón se
  desactiva con su aviso.

## 3. Velocidad de los 4 sprints

Puntos de historia de Jira. Una tarjeta cuenta en el sprint en el que se terminó.

| Sprint | Fechas | Comprometidos | Terminados | Notas |
| --- | --- | --- | --- | --- |
| Sprint 1 · Bases del proyecto | 10 al 15 de noviembre | 28 | 28 | ENT-19 se terminó el 17, antes de cerrar el sprint en Jira |
| Sprint 2 · Rutinas y cuenta | 16 al 22 de noviembre | 28 | 21 | ENT-41 a ENT-43 (7 puntos) pasaron al Sprint 3 |
| Sprint 3 · Calendario e IA | 23 al 29 de noviembre | 36 | 36 | Incluye los 7 que pasaron del Sprint 2 y ENT-127 (1) |
| Sprint 4 · Feedback y entrega | 30 de noviembre al 6 de diciembre | 39 | *al cierre* | Al corte: 3 en Hecho y 19 en revisión |

**Velocidad promedio (sprints 1 a 3): 28.3 puntos por sprint.** Con 4 personas da unos 7 puntos por
persona por sprint, lo que marca la guía.

## 4. Gráfica de trabajo pendiente (burndown)

*Al cierre: Jira → Informes → Gráfico de evolución del sprint (Sprint 4), y pegar aquí la imagen.
También van los de los sprints 1 a 3 para el PDF final.*

## 5. Impedimentos

| Impedimento | Efecto | Qué se hizo o qué falta |
| --- | --- | --- |
| Jira va atrasado respecto a GitHub (ENT-68, ENT-69 y ENT-129 ya están unidos) | El burndown y la velocidad salen más bajos de lo real | Quien une un PR mueve su tarjeta a Hecho el mismo día |
| ENT-65 necesita dos PR (#37 función y #41 app) | La app no se puede probar con fotos reales sin la función publicada | Pablo ya publicó la función; unir #37 y luego #41 |
| `image_picker` es un paquete nuevo (ENT-65) | Hay que correr `flutter pub get` y probar la cámara en el emulador | Avisado en el PR #41 |
| PR #30 y #31 (ENT-70 y ENT-71) abiertos | El override de días grises es parte de la ERS y falta para la prueba integral | Revisarlos antes del jueves para que quede tiempo para ENT-61 |
| Ángel no tiene permisos en el proyecto de Supabase | No puede ver tablas ni correr scripts | Pablo corre los scripts; dar acceso de desarrollador |

## 6. Retrospectiva final

*Pendiente: se llena con lo que acuerde el equipo en la retrospectiva del cierre.*

* **¿Qué funcionó?**
* **¿Qué no funcionó?**
* **Qué haríamos distinto en otro proyecto:**

---

*Reporte de ENT-67. Fuentes: tablero de Jira del proyecto ENT y Pull Requests de
`entren-ando-itm/entren-ando` al 1 de diciembre de 2026.*
