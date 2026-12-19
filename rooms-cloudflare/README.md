# Salas en Cloudflare Workers Free

El Worker solo permite crear salas a perfiles Premium validados en D1. Para entrar o reconectarse se requiere una sesión válida de Manu Anime. Los anfitriones pueden transferir el rol o expulsar a participantes conectados. El servidor vuelve a comprobar el rol antes de aceptar esas acciones.

El Worker añade a cada participante el código de país aproximado que Cloudflare infiere de su conexión. Se muestra como bandera en el chat y en la lista de participantes, y solo se conserva mientras la sala existe.

Un Worker recibe conexiones WebSocket seguras y dirige cada código a su propio Durable Object con SQLite. El objeto verifica al anfitrión, coordina el estado del reproductor y transmite el chat. Cada dispositivo carga su propio video.

Las salas tienen hasta 12 participantes y conservan los últimos 32 mensajes para quienes llegan tarde o se reconectan. En el chat aparecen avisos con el nombre del perfil cuando una cuenta se une o sale. Una reconexión dentro del periodo de gracia conserva la participación y evita duplicar esos avisos. Cuando el anfitrión cierra la sala, se borran el código, el estado y el chat. Si pierde la conexión, la sala se pausa y permite regresar durante 90 segundos. Una alarma elimina los datos y cierra las conexiones restantes al vencer ese plazo. Los WebSockets admiten hibernación entre mensajes.

## Publicar

Usa una cuenta de Cloudflare con **Workers Free**. La configuración declara un Worker, un Durable Object con SQLite y la base D1 de cuentas. Se usa el subdominio `workers.dev` de la cuenta. Cloudflare aplica [las cuotas diarias de Workers y Durable Objects](https://developers.cloudflare.com/durable-objects/platform/pricing/).

Copia `wrangler.example.jsonc` a `wrangler.jsonc`. En la copia local, pon tu dirección pública en `AUTH_ORIGIN` y el identificador de tu base D1 en `database_id`. Si necesitas crear la base, usa `npx wrangler d1 create manu-anime-accounts` después de iniciar sesión en Wrangler.

Desde `rooms-cloudflare`, con Node.js 22.19 o posterior:

```sh
npm ci
npm test
npm run check
npx wrangler login --device --scopes account:read user:read workers_scripts:write --use-keyring
npm run deploy
```

El comando de publicación muestra la dirección HTTPS resultante. Verifica que `/health` responda con `{"status":"ok"}` y usa la dirección base en **Ajustes → Servicio de salas**. Para incorporarla a las compilaciones de Windows o Android, usa `--dart-define=MANU_ROOMS_URL=https://manu-anime-rooms.TU-SUBDOMINIO.workers.dev`.

Los participantes usan Manu Anime con la misma dirección de servicio. El anfitrión comparte el código de ocho caracteres y las personas con sesión iniciada entran con ese código o una invitación. Una versión que incluya la dirección publicada puede configurarla al instalarse.

## Acceso con Google

La app usa Google para comprobar la identidad y D1 para guardar perfiles, fotos y sesiones. Las salas mantienen su estado temporal en sus Durable Objects. Cada cuenta puede editar el nombre y la foto que se muestran en las salas.

La migración `0002_account_tier.sql` asigna el nivel Estándar a las cuentas existentes y nuevas. **Mi cuenta** muestra el nivel guardado en D1. El servidor administra los niveles Estándar y Premium. En las salas, las cuentas Premium muestran una insignia de verificación azul en la lista de participantes y junto a sus mensajes.

La migración `0006_account_google_email.sql` agrega el correo de Google a D1. El servidor lo guarda solo si Google lo marca como verificado. El dato queda disponible en la base para administración. Las cuentas existentes lo registran la próxima vez que vuelven a iniciar sesión con Google. Su ID y su plan se conservan.

En Cloudflare, abre **D1 → manu-anime-accounts → Console** y busca el correo completo. La búsqueda ignora mayúsculas y minúsculas en las direcciones ASCII.

```sql
SELECT id, display_name, tier, google_email
FROM accounts
WHERE google_email = 'persona@ejemplo.com';
```

Si la consulta identifica una sola cuenta, usa su ID para activar Premium. Si aparecen varias cuentas, confirma primero cuál corresponde al usuario.

```sql
UPDATE accounts
SET tier = 'premium'
WHERE id = 'ID_DE_LA_CUENTA'
RETURNING id, display_name, tier;
```

El nivel no forma parte de las opciones que los clientes pueden editar. La asignación manual deja la estructura preparada para Premium mientras se define su acceso en la app.

En Google Auth Platform, registra un cliente de tipo **Aplicación web**. Usa los permisos `openid`, `profile` y `email` y registra esta URL de redirección exacta:

```text
https://manu-anime-rooms.manu-anime-cloudflare-rooms.workers.dev/v1/auth/google/callback
```

Vincula la base de perfiles D1 como `ACCOUNT_DB` y aplica las migraciones. Guarda el ID y el secreto OAuth en Cloudflare. Wrangler solicita los valores de forma interactiva.

```sh
npx wrangler d1 migrations apply manu-anime-accounts --remote
npx wrangler secret put GOOGLE_CLIENT_ID
npx wrangler secret put GOOGLE_CLIENT_SECRET
npm run deploy
```

La ruta HTTPS `/v1/auth/status` indica la disponibilidad del inicio de sesión. La dirección configurada en `AUTH_ORIGIN` corresponde al origen público registrado en Google. La compilación de Flutter usa este origen oficial para las cuentas.

## Amigos y solicitudes

La migración `0003_social.sql` agrega las solicitudes, las amistades y el estado actual de cada sesión a `ACCOUNT_DB`. Aplica la migración antes de publicar el Worker. Las cuentas buscan por nombre público y deben aceptar la solicitud para ver el estado de la otra persona.

La app renueva la presencia cada dos minutos mientras está visible o conectada a una sala. Si pierde la conexión, el estado vence después de 210 segundos desde el último aviso. Las amistades se conservan al cerrar sesión y el estado se calcula por dispositivo.

## Amigos y estado de conexión

La migración `0003_social.sql` añade amistades y presencia a la misma base D1. Aplica las migraciones de `ACCOUNT_DB` antes de publicar una versión del Worker que ofrezca estas rutas.

Las cuentas pueden buscar por el inicio del nombre y enviar solicitudes. La amistad se activa al aceptar. Solo los amigos aceptados pueden consultar el estado de conexión. Cada sesión actualiza su propio estado y se considera desconectada cuando su última actualización supera los 210 segundos o cuando se cierra la sesión. El estado «En sala» indica que el dispositivo reporta que participa en una sala.

## Invitaciones y vetos de sala

La migración `0004_room_invitations.sql` habilita las invitaciones privadas entre amigos confirmados. La cuenta que envía la invitación debe estar conectada a la sala. Las invitaciones aparecen en **Unirse a una sala → Solicitudes** y caducan a los 30 minutos.

La migración `0005_room_presence.sql` permite localizar la sala de un amigo a partir de su presencia por dispositivo. Desde **Amigos**, la conexión requiere una amistad aceptada, que el amigo siga conectado y que la sala sea pública o que exista una invitación vigente para quien se une. El servidor verifica estas condiciones al conectar. Las salas comienzan privadas, el anfitrión puede cambiar el estado y quienes tienen el código pueden seguir usándolo para entrar.

El anfitrión puede expulsar o banear a un participante. El veto se aplica a la cuenta verificada en todas sus conexiones y se elimina al cerrarse la sala.
