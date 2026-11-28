# Decisiones

<a id="d-001"></a>
## D-001 — 2026-11-23 — Peer-to-peer sobre HTTP, sin servidor central
Cada dispositivo corre un servidor HTTP chico y es cliente de los demás. Llega por la LAN o por
Tailscale. Sin nube: nada para mantener, nada que vea los archivos. Costo: los dos tienen que estar
encendidos y alcanzables al mismo tiempo.

<a id="d-002"></a>
## D-002 — 2026-11-23 — HTTP plano + secret por par; cifrado lo da Tailscale
Por Tailscale el tráfico va cifrado (WireGuard); en la LAN de casa va en claro. Se aceptó para la
primera versión porque solo hablan dispositivos vinculados. Siguiente paso posible: TLS con
certificado autofirmado cuyo fingerprint viaje en el QR.

<a id="d-003"></a>
## D-003 — 2026-11-23 — Vinculación simétrica con QR de un solo uso
El QR lleva direcciones + código de un uso (5 min). Quien escanea pide `/v1/pair` y recibe un secret
que los dos guardan. No importa quién escanea a quién; el resultado es el mismo enlace bidireccional.
El link `pasala://pair?d=…` también abre la app desde la cámara del sistema.

<a id="d-004"></a>
## D-004 — 2026-11-23 — Apps nativas separadas, el protocolo como único contrato
SwiftUI en Mac (isla tipo notch, barra de menú, Quick Look) y Kotlin + Compose en Android (share
target, MediaStore, servicio en primer plano). No se comparte código: lo que tiene que coincidir está en
`docs/PROTOCOL.md`.

<a id="d-005"></a>
## D-005 — 2026-11-23 — Servidores HTTP propios y mínimos
Mac: `HTTPServer` sobre Network.framework. Android: `MiniHttpServer`. Ambos para que el cuerpo vaya
directo a disco en streaming y no sumar dependencias de servidor web. Solo HTTP/1.1, una petición por conexión.

<a id="d-006"></a>
## D-006 — 2026-11-23 — Índice SQLite compartido con el MCP; acciones por la app
La app escribe `pasala.db`; `pasala-mcp` la lee directo (WAL). Lo que tiene efectos (mandar, vincular)
pasa por la ruta local de la app (loopback + token 0600) para que haya un solo lugar que mande cosas.

<a id="d-007"></a>
## D-007 — 2026-11-24 — Colecciones definidas por el receptor
Cada receptor arma sus destinos con nombre (en la Mac, carpetas). Los anuncia en `hello`; el que manda
elige una o "Ninguna". Un id desconocido cae en el destino por defecto, nunca rechaza el lote. Android
todavía no define colecciones.

<a id="d-008"></a>
## D-008 — 2026-11-24 — Marca propia: avión de papel con estela
Ícono y marca dibujados para Pasala (`docs/brand/`), no tomados de librerías de íconos, para no
parecerse a otras apps. Misma geometría en las dos plataformas.

<a id="d-009"></a>
## D-009 — 2026-11-24 — iPhone en Swift compartiendo el núcleo con la Mac
Se evaluó unificar Android + iPhone con Kotlin/Compose Multiplatform. Se descartó: obligaba a reescribir
la app Android que ya anda (red, servidor, MediaStore), la extensión de Compartir de iOS igual va en Swift
y la Mac quedaba como un tercer mundo. En cambio `apple/` es un solo paquete Swift: `PasalaCore` + `PasalaKit`
(motor y vistas de marca) los usan la app de Mac, la de iPhone y su extensión. Quedan dos códigos: Apple y Android (Android después compartió el suyo con escritorio, ver D-010).

<a id="d-010"></a>
## D-010 — 2026-11-24 — Windows y Linux en Kotlin, compartiendo el núcleo con Android
Para Windows y Linux se eligió Compose Multiplatform Desktop (JVM) en vez de una tercera base de código.
El protocolo de Android (modelos, `Store`, cliente, servidor HTTP mínimo, vincular, mandar, recibir) pasó a
`kotlin/shared`, una biblioteca Kotlin/JVM que compilan `android/` y `desktop/`. Lo que cambia por plataforma
entra por `ReceiverHost` / `SenderHost` / `Platform` (MediaStore y notificaciones en Android; carpetas, índice
SQLite y bandeja en escritorio). Es JVM puro y no KMP con `commonMain` porque los dos destinos son JVM;
si algún día se suma uno que no lo sea, se convierte. Quedan dos familias de código: Swift (Mac, iPhone) y
Kotlin (Android, Windows, Linux); el contrato entre las dos sigue siendo `docs/PROTOCOL.md`. Costo: un
instalador con su propio Java (~60 MB) y la barra de título la dibuja cada sistema.

<a id="d-011"></a>
## D-011 — 2026-11-28 — Releases desde CI con una sola versión; el APK firmado con la llave de prueba
Cada push a `main` que toca código de las apps compila todo en GitHub Actions (`.github/workflows/release.yml`) y
publica un release `v<VERSION>.<commits>`: Mac universal (zip), Windows (`.msi`), Linux (`.deb` y AppImage) y
Android (`.apk`). La versión sale del archivo `VERSION` más la cantidad de commits, igual en las tres compilaciones,
así un build local nunca queda por debajo del que está instalado. Los nombres de los archivos no cambian entre
versiones para que `releases/latest/download/<nombre>` sirva de link fijo (lo usa la web en `site/`).
El APK se firma con la misma llave de prueba con la que ya estaban instalados los celulares (guardada como secreto
`ANDROID_DEBUG_KEYSTORE_B64`): una llave nueva obligaba a desinstalar y volver a vincular. No es una llave de Play
Store; si algún día se publica ahí, hace falta otra y una migración. iPhone queda afuera: sin cuenta de
desarrollador paga no hay forma de repartir un `.ipa` instalable. La Mac no está notarizada por lo mismo.
