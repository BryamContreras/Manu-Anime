# Servicio Node de salas de Manu Anime

Esta implementación se conserva para instalaciones anteriores y pruebas de compatibilidad. El [servicio para publicaciones nuevas](../rooms-cloudflare/README.md) usa Cloudflare Workers Free.

El servicio transmite el estado de reproducción y los mensajes por WebSocket. Los videos se reproducen en cada dispositivo desde sus propias fuentes. El código de ocho caracteres permite entrar en la sala y el servicio verifica por separado qué conexión pertenece al anfitrión.

## Publicar en Render

El archivo `rooms-server/render.yaml` conserva la configuración de Render de la versión anterior.

| Ajuste | Valor |
| --- | --- |
| Directorio raíz | `rooms-server` |
| Comando de construcción | `npm ci --omit=dev` |
| Comando de inicio | `npm start` |
| Ruta de salud | `/health` |
| Instancias | Una |

Render proporciona una dirección HTTPS y aplica TLS a las conexiones WebSocket. La ruta del servicio de salas es `/v1/rooms`. Comparte la misma dirección publicada entre todos los clientes de Manu Anime.

Las salas y el historial reciente de chat duran mientras la instancia está activa. Un reinicio cierra esas salas. Tras una desconexión del anfitrión, el servicio pausa la sala y permite retomar la sesión durante aproximadamente 90 segundos. Una instancia gratuita de Render puede tardar alrededor de un minuto en despertar después de estar inactiva. [Documentación del plan gratuito](https://render.com/docs/free)

## Pruebas

Dentro de `rooms-server`, ejecuta `npm ci` y `npm test`. Las pruebas crean conexiones temporales dentro del equipo solo para comprobar el protocolo. Los clientes de Manu Anime usan la dirección publicada para las salas por internet.
