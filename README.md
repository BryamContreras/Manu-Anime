# Manu Anime

Aplicación de Flutter para explorar anime, continuar reproducciones y ver videos en Android, iOS, Windows, Linux y macOS.

## Ejecutar en Windows

Estos comandos requieren Flutter 3.47.2 o compatible y la carga de trabajo de escritorio de C++ de Visual Studio.

```powershell
flutter pub get
flutter run -d windows
```

`flutter build windows --release` genera la carpeta ejecutable en `build/windows/x64/runner/Release`. Para distribuirla, conserva el ejecutable, las DLL y el directorio `data` juntos.

## Compilar para Android

```powershell
flutter build apk --release
```

El APK queda en `build/app/outputs/flutter-apk/app-release.apk`. La configuración de Flutter usa la firma de depuración para este paquete de prueba.

## Compilaciones en GitHub Actions

El workflow **Compilar aplicaciones** se ejecuta con los cambios en `main` y también se puede iniciar manualmente desde **Actions** seleccionando la rama. Los paquetes se descargan en **Artifacts**. El workflow no crea releases ni prereleases.

| Archivo | Compatibilidad |
| --- | --- |
| APK ARMv8 | `arm64-v8a` |
| APK ARMv7 | `armeabi-v7a` |
| APK x86 de 64 bits | `x86_64` |
| APK universal ARM | `arm64-v8a` y `armeabi-v7a` |
| Instalador `.exe` | Windows x64. Crea un acceso en Inicio y ofrece una casilla para añadirlo al escritorio. |
| `iOS-unsigned.ipa` | iPhone y iPad con iOS 15 o posterior. Requiere firma antes de instalar. |
| `macOS-x86_64.pkg` | Instalador para Mac con procesador Intel y macOS 12 o posterior. |
| `macOS-arm64.pkg` | Instalador para Mac con Apple Silicon y macOS 12 o posterior. |
| `amd64.deb` | Ubuntu 24.04 y Debian con GTK 3 y libmpv 2 en x64. |
| `x86_64.rpm` | Fedora x64 con GTK 3 y mpv-libs. |

Flutter admite `x86_64` para Android de escritorio o emuladores compatibles. Los APK de prueba de una misma ejecución comparten certificado de depuración. Para actualizar una instalación existente, Android requiere que ambas compilaciones usen el mismo certificado. [Arquitecturas de Flutter](https://docs.flutter.dev/deployment/android#what-are-the-supported-target-architectures) · [Firma de aplicaciones Android](https://developer.android.com/studio/publish/app-signing).

### iOS y macOS

Se necesita macOS con Xcode y CocoaPods. Después de `flutter pub get --enforce-lockfile`, usa `flutter build ios --release --no-codesign` o `flutter build macos --release`. Los pasos para empaquetar y verificar la estructura están en [build-apple.yml](.github/workflows/build-apple.yml).

Los instaladores `.pkg` de macOS colocan la aplicación en `/Applications`. Cada paquete contiene el ejecutable y las bibliotecas de su arquitectura. La aplicación tiene firma ad hoc y el instalador se distribuye sin notarización.

El IPA contiene `Payload/Runner.app`. Al firmar con GBox, conserva el identificador de la aplicación y el equipo de firma entre actualizaciones siempre que sea posible. Instala encima de la versión anterior para conservar los datos. Una instalación limpia o un cambio de identidad pueden dejar la biblioteca anterior fuera del alcance de la app.

En iOS los videos y las miniaturas se guardan en `Documents/Manu-Anime` dentro del contenedor privado de la aplicación. El historial guarda el identificador de cada descarga. Al abrir una entrada antigua se resuelve su ubicación actual y se sustituye la ruta absoluta guardada. También se buscan las copias anteriores en `Application Support/videos`. Las demás plataformas usan el directorio de soporte de la aplicación. Un cambio de ruta no permite recuperar archivos eliminados.

### Linux

Para instalar usa `sudo apt install ./Manu-Anime-*-amd64.deb` o `sudo dnf install ./Manu-Anime-*-x86_64.rpm`. Abre **Manu Anime** desde el menú o ejecuta `manu-anime`. Para recordar la sesión se necesita un servicio de secretos de escritorio como GNOME Keyring.

Para generar ambos paquetes en Ubuntu x64, instala las dependencias de [build-linux.yml](.github/workflows/build-linux.yml) y ejecuta lo siguiente desde la raíz del repositorio.

```sh
flutter pub get --enforce-lockfile
flutter build linux --release --no-pub
bash .github/scripts/package-linux.sh
```

Los paquetes quedan en `build/linux-artifacts`. Actions comprueba que la aplicación abre su ventana en Ubuntu y en un contenedor de Fedora.

## Catálogo y reproducción

AniList aporta las fichas, títulos, portadas, sinopsis, estado y búsquedas. La app consulta AniZip por el ID exacto de AniList para completar la información por episodio. Kitsu aporta datos adicionales cuando hay una relación verificada entre fichas. Cuando faltan títulos de episodios, la app puede mostrar nombres genéricos para los que AniList confirma. También se puede buscar un episodio por número.

La app utiliza IDs propios derivados del ID de AniList. En la migración inicial convierte los IDs Kitsu del historial y las descargas solo cuando encuentra una relación exacta entre ambas fichas. Mantiene intactos los archivos de video y los registros que no puede verificar; vuelve a intentar resolver estos últimos más adelante.

La búsqueda del catálogo está en **Explorar**. La navegación cambia entre una barra inferior, un riel y un panel lateral según el espacio disponible. Las filas de **Inicio** se desplazan horizontalmente con el dedo, el panel táctil o el ratón. **Continuar viendo** muestra hasta 12 animes distintos, ordenados por su reproducción más reciente, con la miniatura horizontal del episodio cuando el catálogo la incluye.

**Explorar** incluye las fichas con servidores compatibles para el primer episodio. **Calendario** abre en **Toda la semana**, con un carrusel por día desde hoy. El selector permite ver **Hoy** o una fecha concreta. Usa los horarios de Taizen en la hora local y comprueba los servidores de cada episodio ya emitido. Para futuras emisiones de una serie, comprueba la disponibilidad a partir de su primer episodio. [Datos de Taizen](https://taizen.moe).

El botón **Traducir** envía la sinopsis en inglés a MyMemory cuando lo pulsas. Puedes alternar entre la traducción y el texto original. [Límites de MyMemory](https://mymemory.translated.net/doc/usagelimits.php).

Abre una ficha y elige un episodio para buscar servidores en JKAnime, TioAnime, MonosChinos, AnimeAV1 y TVAnime. El selector agrupa las fuentes en Sub-Español, Doblado y otros idiomas según la disponibilidad. Dentro de cada grupo aparecen primero las tarjetas que respondieron más rápido. Los milisegundos indican el tiempo hasta la respuesta HTTP. El indicador es verde por debajo de 500 ms, ámbar de 500 a 1499 ms y rojo a partir de 1500 ms o cuando falla la medición.

El selector muestra fuentes que el reproductor interno admite, como HLS de JKAnime o archivos de MP4Upload y YourUpload cuando el proveedor publica una dirección compatible. En Windows, el modo de ventana llena el área de la app conservando el marco del sistema; el botón inferior expande el video sin marco a todo el monitor. F11 alterna entre ambos modos. En el teléfono, la reproducción individual se abre directamente en pantalla completa horizontal. Si falla el inicio, el reproductor intenta otra fuente del mismo idioma.

La búsqueda por episodio usa los títulos equivalentes de AniList para identificar la temporada. AnimeAV1 y TVAnime comprueban el identificador de MyAnimeList cuando está disponible en ambas fichas. **Continuar** recupera el último episodio y su posición guardada, o abre el siguiente cuando terminaste un episodio y el catálogo registra el que sigue.

| Zona del reproductor | Acción |
| --- | --- |
| Izquierda | Desliza hacia arriba o abajo, o usa la rueda, para ajustar el brillo. Doble toque o clic retrocede 10 segundos. |
| Centro | Un toque o clic pausa o reanuda. |
| Derecha | Desliza o usa la rueda para ajustar el volumen. Doble toque o clic avanza 10 segundos. |

En Android el brillo se aplica a la ventana de reproducción. En Windows ajusta la imagen del video. La velocidad, los subtítulos y el selector de audio para videos con varias pistas están en la esquina inferior derecha. Usa la flecha superior para volver a los servidores.

En Android 8.0 o posterior, al cambiar de app durante la reproducción, el video sigue en una miniventana si el dispositivo admite Picture-in-Picture. También funciona dentro de una sala. [Picture-in-Picture en Android](https://developer.android.com/develop/ui/views/picture-in-picture).

Los botones de episodio anterior y siguiente aparecen junto al control de reproducción. En una sala móvil, el video se muestra sobre el chat. Pantalla completa gira el reproductor a horizontal y el botón de sala de los controles abre el chat como panel. La flecha para regresar sale de la sala. Si el chat está cerrado, los mensajes recientes se desplazan por la parte superior del video. **Saltar OP** aparece al llegar a los cinco segundos del episodio y avanza 85 segundos desde la posición actual. Puedes cerrarlo con ×. En una sala, el anfitrión controla el salto y el cambio de episodio.

**Siguiente episodio automático** viene activado en Ajustes. Al terminar un episodio, el reproductor intenta abrir el siguiente si está disponible. En una sala se aplica la preferencia del anfitrión.

Usa el botón de descarga en la lista de episodios o en el reproductor. Desde la lista se prueban los servidores según su tiempo de respuesta. Desde el reproductor se prioriza el servidor actual y se prueban otros del mismo idioma si falla. En **Descargas**, abre la tarjeta de un anime para ver y reproducir sus episodios guardados. Cuando el catálogo publica las imágenes, la app intenta guardar la portada y las miniaturas de las descargas nuevas para verlas sin conexión.

Las descargas de episodios requieren un archivo compatible, como MP4 o WebM. Si una fuente solo ofrece una lista HLS o DASH, se busca otro servidor que entregue el archivo. **Descargas** también permite importar un video local o añadir un enlace directo desde su menú. El progreso de reproducción se guarda en el dispositivo.

## Salas

Para entrar a una sala, inicia sesión con tu cuenta de Manu Anime. Las cuentas Estándar pueden unirse y solo las cuentas Premium pueden crear salas. El chat muestra «Se ha unido» y «Se ha ido» con el nombre de la persona. Todos pueden pulsar los avatares apilados para ver a los participantes e invitar amigos. Las invitaciones llegan a **Unirse a una sala → Solicitudes** y vencen a los 30 minutos. El anfitrión puede hacer clic derecho en un mensaje, mantenerlo pulsado en móvil o usar el menú de cada persona para expulsarla, transferir el rol de anfitrión o banear su cuenta mientras exista esa sala.

Las cuentas de Manu Anime se validan en [su servicio oficial de salas en Cloudflare](rooms-cloudflare/README.md). Si tienes otra dirección guardada en **Ajustes → Servicio de salas**, la app te ofrece usar el servicio oficial al crear o unirte a una sala.

Reproduce un episodio del catálogo y pulsa **Crear sala** en los controles del video. El anfitrión puede ver y copiar el código de ocho caracteres. Quien recibe el código abre **Unirse a una sala** desde Inicio. El anfitrión puede pausar, buscar otra posición y cambiar de episodio para todos. Cada dispositivo abre su propia fuente de video, con preferencia por la misma fuente y el mismo idioma. Al cerrar la sala, los participantes vuelven a Inicio.

El engranaje del chat agrupa el código, el estado, las invitaciones, el cambio de episodio y la salida. Las salas empiezan privadas y el anfitrión puede cambiar su estado. En **Mi cuenta → Amigos**, haz clic derecho o mantén pulsado a un amigo para eliminarlo o unirte a su sala. El acceso desde Amigos requiere una sala pública o una invitación vigente. La pestaña **Solicitudes** muestra cuántas invitaciones o solicitudes recibidas quedan pendientes.

Desde **Iniciar sesión** puedes abrir el acceso con Google en tu navegador. En **Mi cuenta** se editan el nombre y la foto que ven los compañeros de sala. La cuenta requiere que el cliente OAuth esté [configurado en el servicio de Cloudflare](rooms-cloudflare/README.md#acceso-con-google).

**Mi cuenta** muestra el plan guardado en Cloudflare. Las cuentas comienzan con el plan Estándar y el servicio admite también el plan Premium.

Las cuentas Estándar pueden abrir **Obtener Premium VIP** desde Perfil para consultar los beneficios y acceder a Ko-fi. Las personas sin sesión y las cuentas Estándar ven en Inicio una invitación que pueden abrir para ir a Perfil o cerrar desde la propia tarjeta.

## Publicidad

**Windows** se distribuye sin anuncios ni promoción en Inicio. **Linux y macOS** muestran una promoción propia de Premium VIP durante cinco segundos, con opción de omitirla. Para sustituirla por un video directo de patrocinador configura la variable pública `DESKTOP_AD_VIDEO_URL` con una URL HTTPS. Esta reproducción no genera impresiones de Unity. [Plataformas admitidas por Unity Ads](https://docs.unity.com/en-us/grow/ads/references/faq).

Actions incluye los identificadores públicos del proyecto de cada plataforma. En **iOS**, el SDK nativo de Unity Ads se instala con CocoaPods. Puedes cambiar los valores mediante `UNITY_ADS_IOS_GAME_ID` y `UNITY_ADS_IOS_REWARDED_PLACEMENT_ID`. En **Android**, las variables equivalentes son `UNITY_ADS_ANDROID_GAME_ID` y `UNITY_ADS_ANDROID_REWARDED_PLACEMENT_ID`.

En un Mac, para probar Unity Ads en iOS con la misma configuración que Actions, usa el siguiente comando. Sin los dos identificadores, las compilaciones locales de iOS muestran la promoción propia.

```sh
flutter build ios --release --no-codesign \
  --dart-define=UNITY_ADS_IOS_GAME_ID=800542990 \
  --dart-define=UNITY_ADS_IOS_REWARDED_PLACEMENT_ID=Manu_Anime_IOS \
  --dart-define=UNITY_ADS_TEST_MODE=true
```

Las variables de compilación se configuran en **Settings → Secrets and variables → Actions → Variables** o localmente mediante `--dart-define=NOMBRE=valor`. Los valores se incluyen en el binario. No introduzcas credenciales, API keys ni enlaces privados. En Actions, `UNITY_ADS_ANDROID_TEST_MODE` y `UNITY_ADS_IOS_TEST_MODE` permiten elegir el modo por plataforma y prevalecen sobre `UNITY_ADS_TEST_MODE`. El modo predeterminado en ambas plataformas es de prueba.

### Compilación local de Android

Manu Anime usa directamente el SDK de Unity Ads. En el [panel de Unity Ads Monetization](https://docs.unity.com/en-us/grow/ads/process-overview), copia el **Game ID** de Android y el **Placement ID** de un anuncio **Rewarded** habilitado para integración directa. Usa los identificadores del proyecto de Manu Anime asociado a `app.manuanime.manu_anime`.

Compila el APK de prueba para ARMv7 y ARM64 con estos valores:

```powershell
flutter build apk --release --target-platform android-arm,android-arm64 `
  --dart-define=UNITY_ADS_ANDROID_GAME_ID=TU_GAME_ID_DE_ANDROID `
  --dart-define=UNITY_ADS_ANDROID_REWARDED_PLACEMENT_ID=TU_PLACEMENT_ID `
  --dart-define=UNITY_ADS_TEST_MODE=true
```

Las compilaciones locales de Android sin ambos identificadores tienen desactivados los anuncios. Antes de usar `UNITY_ADS_TEST_MODE=false`, confirma con Unity que la ubicación sea compatible con el SDK directo y que admita el canal de distribución elegido. [Integración y ubicaciones de Unity Ads](https://docs.unity.com/en-us/grow/ads/mediation/unity-ads-in-mediation) · [Estado de Waterfall](https://docs.unity.com/en-us/grow/dashboard/waterfalls)

Para firmar los APK con una clave de distribución estable, configura los cuatro secretos de Actions. `MANU_ANDROID_KEYSTORE_BASE64` contiene el archivo del almacén de claves codificado en base64. Los demás son `MANU_ANDROID_STORE_PASSWORD`, `MANU_ANDROID_KEY_ALIAS` y `MANU_ANDROID_KEY_PASSWORD`. En compilaciones locales usa esas tres variables de entorno y `MANU_ANDROID_KEYSTORE_PATH` con la ruta al archivo. Sin estas opciones, los APK se firman con la clave de depuración. Conserva una copia privada de la clave de distribución para firmar las siguientes versiones. [Firma de aplicaciones Android](https://developer.android.com/studio/publish/app-signing).

Cuando hay publicidad habilitada, se ofrece a invitados y cuentas Estándar al elegir un servidor. Completar un anuncio habilita ese episodio durante la visita al reproductor. Si el servicio no entrega un anuncio, la reproducción continúa. Las cuentas Premium, las salas, las descargas y el avance automático quedan fuera de este flujo.

## Ilustración

La ilustración que se usó en Inicio se conserva en `assets/art/hero.jpg`. Se creó con ImageGen.

<details>
<summary>Prompt de ImageGen</summary>

```text
Use case: illustration-story. Generate an original landscape horizontal 1536x1024 anime-inspired key art for a desktop anime catalog home page, no typography. Cinematic train platform above a dense hillside Japanese town at blue hour. On the right third, small silhouette of a lone traveler in a saffron coat holding a satchel, facing a descending mountain railway and a luminous warm carriage; upper right opening shows cloud banks and last gold along a distant mountain ridge. A few falling warm leaves, richly hand-painted cel-animation background, careful depth, atmospheric indigo and teal shadow, amber station lamps with limited red highlights. Keep left 45 percent dark navy and relatively sparse so white UI overlay can be read, dry dark platform and distant shadows in that area. Wide composition able to crop vertically to around 2.8:1 with traveler and train centered in the central horizontal band. Entirely original scene and people, no branded marks, no text, no watermark. Strong contrast, restrained cinematic palette, crisp painterly detailing rather than blur.
```

</details>
