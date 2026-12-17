import { createRoomsServer } from './rooms.js';

const port = Number(process.env.PORT ?? 10000);
const { server, close } = createRoomsServer();

server.listen(port, '0.0.0.0', () => {
  console.log(`Servicio de salas en el puerto ${port}.`);
});

process.on('SIGTERM', close);
process.on('SIGINT', close);
