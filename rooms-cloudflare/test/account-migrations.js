import { readFile } from 'node:fs/promises';

export async function applyAccountMigration(db, filename) {
  const sql = await readFile(new URL(`../migrations/${filename}`, import.meta.url), 'utf8');
  await db.batch(sql.split(';').map((statement) => statement.trim()).filter(Boolean)
    .map((statement) => db.prepare(statement)));
}
