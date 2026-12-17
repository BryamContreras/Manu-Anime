const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

export const roomCodePattern = new RegExp(`^[${alphabet}]{8}$`);

export function newRoomCode() {
  const random = crypto.getRandomValues(new Uint8Array(8));
  return Array.from(random, (byte) => alphabet[byte & 31]).join('');
}
