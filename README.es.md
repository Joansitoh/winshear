<p align="center">
  <img src="docs/img/logo.svg" width="96" height="96" alt="">
</p>

<h1 align="center">winshear</h1>

<p align="center">
  <b>El limpiador de Windows 10 y 11 que te dice qué pierdes antes de tocar nada y sabe volver atrás.</b>
</p>

<p align="center">
  <a href="https://github.com/Joansitoh/winshear/actions/workflows/check.yml"><img alt="Comprobaciones" src="https://github.com/Joansitoh/winshear/actions/workflows/check.yml/badge.svg"></a>
  <img alt="Windows: 10 | 11" src="https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4">
  <img alt="PowerShell: 5.1" src="https://img.shields.io/badge/PowerShell-5.1-5391FE?logo=powershell&logoColor=white">
  <a href="LICENSE"><img alt="licencia: MIT" src="https://img.shields.io/badge/licencia-MIT-2ea44f"></a>
  <img alt="idioma: EN | ES" src="https://img.shields.io/badge/idioma-EN%20%7C%20ES-8250df">
  <img alt="dependencias: ninguna" src="https://img.shields.io/badge/dependencias-ninguna-555555">
</p>

<p align="center">
  <a href="#qué-ganas">Qué ganas</a> ·
  <a href="#windows-normal-y-windows-despejado">Antes y después</a> ·
  <a href="#los-cuatro-niveles">Niveles</a> ·
  <a href="#cómo-se-usa">Cómo se usa</a> ·
  <a href="#disco">Disco</a> ·
  <a href="#volver-atrás">Volver atrás</a> ·
  <a href="#hasta-dónde-fiarte">Hasta dónde fiarte</a> ·
  <a href="#para-quien-quiera-colaborar">Colaborar</a>
</p>

<p align="center">
  <a href="README.md">English</a> · <b>Español</b>
</p>

<p align="center">
  <img src="docs/img/start-es.png" width="820" alt="Pantalla de inicio con los cuatro niveles">
</p>

Anuncios, telemetría, funciones de IA, apps de serie, Edge, OneDrive y servicios que trabajan solos: winshear quita lo que no pediste, hasta donde tú quieras llegar.

- 🧹 **471 cambios en cuatro niveles**, del inofensivo al extremo, y opciones sueltas aparte.
- 🧭 **Modo guiado**: cosa por cosa (Edge, Cámara, Xbox...), con un medidor de lo que cambia tu lista y de lo que pierdes.
- ↩️ **Deshacer pone tu valor**, el que había, no uno «por defecto» supuesto.
- 🔍 **Se comprueba a sí mismo**: tras cada cambio vuelve a leer Windows, y si no ha funcionado lo dice.
- 📚 **Pruebas en cada ajuste**: nada de placebo. Lo que dejamos fuera está escrito, con el motivo.
- 💽 **Una sección entera de disco**: estado, qué ocupa espacio en segundos, restos, repetidos, compresión y limpiezas.
- 🎮 **Juegos**: qué los frena en tu PC, de la pantalla a la memoria, y solo ajustes con algo detrás.
- 📊 **Qué consume**: memoria y procesador por programa, y qué arranca con Windows.
- 🛡️ **Claro con la seguridad**: lo que la baja no está en ningún nivel y te avisa sin rodeos.
- 📦 **Sin dependencias**: Windows PowerShell y archivos JSON que cualquiera puede leer.

> [!NOTE]
> Primera versión. Probada en Windows 11 24H2 y 26H2, todavía no en Windows 10, Home ni Pro: mira [Hasta dónde fiarte](#hasta-dónde-fiarte).

## Qué ganas

Medido por nosotros en un Windows 11 26H2 completo, nuevo y actualizado, reiniciando antes de cada medición:

<!-- GAINS -->
| medido | Equilibrado | Fuerte | Extremo |
|---|---:|---:|---:|
| Ajustes aplicados | 116 | 176 | 212 |
| Espacio liberado en disco | 3.100 a 3.105 MB | 4.292 a 4.297 MB | 11.541 a 11.546 MB |
| Paquetes de apps quitados | 3 | 24 | 50 |
| Procesos menos en reposo | 3 a 7 | 3 a 7 | 15 a 19 |
| Servicios apagados | 3 | 13 | 28 |
| Tareas programadas apagadas | 15 | 20 | 21 |
<!-- /GAINS -->

- **La memoria no está en la tabla.** Medida nada más arrancar cambia más por sí sola que por el nivel elegido. En Windows Sandbox, que tiene poco en marcha, bajó entre 38 y 195 MB. En un PC con Teams, OneDrive, Copilot, widgets y programas del
  fabricante hay más que quitar, pero eso no lo hemos medido y no vamos a inventar la cifra.
- Estas cifras se tomaron cuando los niveles aún quitaban 2, 8 y 12 funciones antiguas de Windows que ahora se eligen aparte, así que hoy cada nivel hace esos cambios de menos y libera algo menos.
- **El espacio** es lo que dice el propio Windows, restos de su última actualización incluidos. En Extremo, buena parte es el espacio que Windows reserva para actualizaciones.

Las apps que más ocupan, instaladas una a una:

<!-- SIZES -->
| app | MB | nivel |
|---|---:|---|
| Power Automate | 1253 | Fuerte |
| Herramienta Recortes | 585 | Extremo |
| Fotos | 527 | Extremo |
| Paint | 436 | Fuerte |
| Microsoft Teams | 392 | Fuerte |
| Xbox | 358 | Fuerte |
| Microsoft 365 Copilot | 326 | Equilibrado |
| Copilot | 311 | Equilibrado |
| Obtener ayuda | 272 | Fuerte |
| Enlace Móvil | 178 | Fuerte |
<!-- /SIZES -->

Además, según tu PC:

- **Hibernación** (nivel Fuerte): borra `hiberfil.sys`, un archivo de varios GB que crece con la memoria RAM que tengas.
- **Espacio reservado para actualizaciones** (nivel Extremo, ya incluido en la tabla): unos 7 GB según [Microsoft](https://techcommunity.microsoft.com/blog/windows-itpro-blog/managing-reserved-storage-in-windows-10-environments/1297070),
  que dio esa cifra para Windows 10. En Windows 11 puede variar.

Todas las lecturas están en [docs/GAINS.md](docs/GAINS.md).

### Qué no vas a ganar

**No prometemos más FPS.** No encontramos ni una medición seria de que los «trucos para juegos» del registro los den en un Windows actual, y algunos
empeoran las cosas. Están descartados, con el motivo, en [docs/research/gaming.md](docs/research/gaming.md).

## Windows normal y Windows despejado

El mismo Windows 11 26H2, antes y después de «Extremo» y de reiniciar. Al buscar «edge», las sugerencias de Bing ya no están.

![Búsqueda con sugerencias de Bing, y sin ellas](docs/img/before-after-search-es.png)
![Inicio con diez apps ancladas, y con cuatro](docs/img/before-after-start-es.png)
![Barra de tareas con el tiempo y la vista de tareas, y sin ellos](docs/img/before-after-taskbar-es.png)

| | Windows de serie | Con «Equilibrado» | Con «Extremo» |
|---|---|---|---|
| Anuncios en Inicio, bloqueo, Explorador y Configuración | Sí | No | No |
| Buscar en Inicio | Mezcla resultados web | Solo tu PC | Solo tu PC |
| Widgets y noticias | Sí | No | No |
| Copilot y Recall | Sí, donde estén disponibles | No | No |
| Datos de diagnóstico | Obligatorios y opcionales | Solo los obligatorios | Servicio de telemetría apagado |
| Edge | Avisos, compras, recompensas | Sin avisos ni extras | Igual; desinstalarlo se elige aparte |
| OneDrive | Instalado | Sigue ahí | Desinstalado, si no pones archivos en riesgo |
| Teams, Outlook nuevo, Xbox, Clipchamp | Instalados | Siguen ahí | Fuera |
| Fotos, Calculadora, Bloc de notas | Instalados | Siguen ahí | Fuera |
| Seguridad y actualizaciones de seguridad | Activas | **Activas** | **Activas** |

## Los cuatro niveles

| Nivel | Para quién |
|---|---|
| **Seguro** | Para cualquiera. No echarás nada de menos y todo se deshace. |
| **Equilibrado** (recomendado) | Quita lo que casi todo el mundo considera de más. No toca apps que quizá instalaste tú. |
| **Fuerte** | Para quien sabe lo que quiere: también se van apps y funciones que hay quien usa. |
| **Extremo** | Queda poco más de lo que Windows necesita para arrancar, actualizarse, abrir apps, imprimir por cable, conectarse y sonar. |

Cada nivel incluye los anteriores, y siempre puedes marcar o desmarcar uno a uno. **Ningún nivel baja tu seguridad**: apagar Defender, el control de
cuentas o las actualizaciones está en una sección aparte, se elige de uno en uno y avisa de a qué te expones.

## Cómo se usa

Abre PowerShell o Terminal y pega esto:

```powershell
irm https://raw.githubusercontent.com/Joansitoh/winshear/main/get.ps1 | iex
```

Descarga la última versión, la comprueba, la instala en `C:\Program Files\winshear` y abre la ventana. Windows pide permiso de administrador.
Desde entonces es una app más: busca **winshear** en Inicio.
Después elige un nivel, o pulsa **Guíame** para elegir cosa por cosa, repasa la lista y pulsa **Revisar cambios**. Nada cambia hasta que lo confirmas.

![Modo guiado: Edge, Chrome, Brave... con tres botones cada uno, y el medidor debajo](docs/img/guide-es.png)

**Actualizaciones**: al abrirse pregunta a GitHub si hay una versión más nueva y, si la hay, enseña un botón **Actualizar**. Nunca se actualiza solo. Solo pregunta el número de la última versión; GitHub ve tu dirección IP, como al abrir cualquier página.
Para que no pregunte, crea una variable de entorno del sistema `WINSHEAR_NO_UPDATE_CHECK` con el valor `1`.

**Desinstalar**: en *Configuración > Aplicaciones*, como las demás. Deshaz antes lo que quieras recuperar. [`get.ps1`](get.ps1) es corto: léelo antes de pegar la línea si quieres.

<details>
<summary>Sin el comando: descargar el zip</summary>

1. Descarga `winshear.zip` desde [Releases](https://github.com/Joansitoh/winshear/releases). Antes de extraerlo: clic derecho > Propiedades > **Desbloquear**. Extráelo donde solo escribas tú.
   Aún no lleva firma digital, así que Windows puede avisar. Para saber que la descarga está completa, compara `Get-FileHash winshear.zip` con el `.sha256` que lo acompaña.
2. Haz doble clic en **`winshear.cmd`** y acepta el permiso de administrador. Así no se instala nada: no sale en Inicio, y para quitarlo se borra la carpeta.

</details>

![Un ajuste con sus cambios exactos y sus fuentes](docs/img/details-es.png)

Desde la terminal, en la carpeta de winshear:

```powershell
.\winshear.cmd status                               # qué está ya hecho (no cambia nada)
.\winshear.cmd preview -Preset strong               # qué cambiaría exactamente (no cambia nada)
.\winshear.cmd apply   -Preset balanced             # aplicarlo; pregunta antes (-Yes en scripts)
.\winshear.cmd apply   -Only apps.clipchamp,telemetry.*
.\winshear.cmd usage                                # qué consume memoria y procesador (solo mira)
.\winshear.cmd disk                                 # salud y espacio de los discos
.\winshear.cmd scan    -Path C:\                    # qué carpetas y archivos ocupan más (solo mira)
.\winshear.cmd duplicates -Path D:\                 # archivos con el mismo contenido (solo mira)
.\winshear.cmd compress -Path D:\Juegos\X          # dice cuánto ahorraría y luego pregunta
.\winshear.cmd history                              # lo que se puede deshacer
.\winshear.cmd undo                                 # dejarlo todo como estaba
```

Con `-Json` sirve para automatizar. Códigos de salida: 0 bien, 1 algo falló, 2 uso incorrecto o rechazado.

## Juegos

La página mira lo que de verdad frena los juegos: una pantalla a menos Hz de los que puede, un solo módulo de memoria, memoria por debajo de su velocidad, un plan de energía que frena el procesador, grabación en segundo plano.
También dice lo que está bien, y qué ganas o arriesgas con cada cosa.

![Qué frena los juegos, con datos de ejemplo](docs/img/games-es.png)

Los ajustes para juegos son pocos a propósito. La mayoría de los «trucos de FPS» que circulan no los ha medido nadie, o no hacen nada en el Windows de hoy: se quedan fuera, con el motivo. En nuestras primeras medidas, en Fortnite, dos de los nuestros no dieron una mejora que se pueda demostrar ([qué medimos](docs/TESTING.md), en inglés); el resto aún no lo hemos medido. Cada uno dice lo poco que promete.

## Qué consume

Antes de apagar nada, mira qué pesa de verdad: memoria y procesador de cada programa durante unos segundos, Windows separado de tus programas, y los programas que arrancan al iniciar sesión.
Solo mira. En la mayoría de los PC son el navegador y los programas, no Windows.

![Memoria por programa, con datos de ejemplo](docs/img/use-es.png)

## Disco

Una sección aparte para saber cómo están tus discos y recuperar espacio:

![Estado de los discos, con datos de ejemplo](docs/img/disk-es.png)

- **Estado**: salud de cada disco, temperatura, cuánta vida lleva gastada, horas de uso y cuánto se ha escrito en él. Se lo pregunta al propio disco, y la mayoría
  contesta sin permiso de administrador.
- **Dónde está el espacio**: las carpetas y los archivos que más ocupan. Con permiso de administrador lee la tabla de archivos de la unidad en vez de abrir carpeta por carpeta: en nuestra máquina de pruebas, 0,7 segundos en vez de 12, y el total coincide al byte con el de Windows.
- **Se puede quitar**: carpetas que vuelven solas cuando hacen falta: resultados de compilar, paquetes de proyectos, descargas que guardan las herramientas de programación, cachés de juegos
  y programas. Una carpeta solo sale si hay pruebas de lo que es, nunca por el nombre.
- **Repetidos**: archivos con exactamente el mismo contenido, comparados byte a byte. Siempre se queda uno de cada.
- **Comprimir una carpeta**: un juego o un programa ocupa menos y funciona igual, con la compresión que Windows usa para sí mismo. Antes dice cuánto ganarías, y puedes dejarla como estaba.
- **Limpiar**: temporales y volcados antiguos, papelera, caché de los navegadores, restos de actualizaciones, Windows anterior y copias viejas de controladores. Cada cosa
  dice cuánto libera en tu PC antes de tocarla.
- **Optimizar**: TRIM en los SSD y desfragmentar en los discos duros. Windows ya lo hace cada semana; aquí puedes pedirlo cuando quieras.

![Lo que se puede quitar, con datos de ejemplo](docs/img/disk-left-es.png)

Lo que marcas va a la papelera. Si está desactivada, no se toca nada; si algo no cabe en ella, Windows te pregunta antes. Windows y los programas instalados no salen nunca en estas listas.

No hay «limpiador de registro» ni borrado de miniaturas: no ganas nada con ellos.

## Volver atrás

Antes de cada cambio se guarda el valor que había. Deshacer pone **ese** valor, no uno «por defecto» supuesto. Si otra cosa lo cambió después, lo dice y no lo pisa.

Lo que no vuelve del todo:

- Las apps se reinstalan desde la Store, sin los datos que guardaban solo en tu PC. Unas pocas, ya retiradas por Microsoft, no vuelven.
- Las limpiezas de disco son definitivas.
- Las funciones antiguas de Windows (el reproductor antiguo, PowerShell ISE, la escritura a mano...) no están en ningún nivel: se eligen una a una. Para devolverlas, Windows tiene que descargarlas y reconstruirlas, tarda muchos minutos, y en nuestra prueba 10 fallaron al volver todas a la vez.
- Windows devuelve algunas cosas por su cuenta: en nuestra prueba reinstaló la app de widgets al reiniciar, aunque su botón siguió quitado. Tras una actualización grande, vuelve a mirar el estado.

Cada ajuste lo avisa antes de aplicarse.

## Qué lo hace diferente

- **Se comprueba solo.** Tras cada cambio vuelve a leer Windows. Si no ha funcionado, dice que ha fallado.
- **Cada ajuste enseña sus pruebas**, y los trucos famosos que hemos dejado fuera están escritos con el motivo.

## Hasta dónde fiarte

Probado en dos versiones de Windows 11: la 24H2 en Windows Sandbox y una 26H2 completa, con todas sus apps, en una máquina virtual. Con «Extremo» aplicado, Windows arranca y
siguen funcionando el escritorio, la red, el sonido, la impresión y las actualizaciones; al deshacerlo, los ajustes y servicios que comprobamos vuelven a estar como antes.
Además, cada vez que cambian el motor o el catálogo, GitHub aplica «Equilibrado», lo deshace y compara, en Windows 11 para ARM y en Windows Server 2025. Si eso falla, no sale ninguna versión.

**Todavía sin probar:** Windows 10, las ediciones Home y Pro, más que Equilibrado en ARM, e instalar una actualización mensual con un nivel puesto.
Detalle en [docs/TESTING.md](docs/TESTING.md), y ajuste por ajuste en [docs/TESTED.md](docs/TESTED.md). Haz copia de lo importante antes de usarlo.

## Requisitos

Windows 10 22H2 o Windows 11, de 64 bits, y una cuenta de administrador. No hay que instalar nada más.

## Para quien quiera colaborar

- [docs/SCHEMA.md](docs/SCHEMA.md): cómo se escribe un ajuste. `pwsh tools/Test-Catalog.ps1` lo comprueba.
- [docs/DECISIONS.md](docs/DECISIONS.md): por qué es como es, límites conocidos y qué viene después.
- Las pruebas que cambian Windows solo se ejecutan dentro de Windows Sandbox o de una máquina virtual.

Para ayudar: [CONTRIBUTING.md](CONTRIBUTING.md) (en inglés). Un problema de seguridad: [SECURITY.md](SECURITY.md), en privado.

## Licencia

[MIT](LICENSE). Se ofrece sin ninguna garantía: haz una copia de seguridad.
