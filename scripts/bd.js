/* =====================================================================
   TUTORMATCH - Crea la base ejecutando supabase/schema.sql
   (lo mismo que pegarlo en el SQL Editor de Supabase y pulsar RUN)
     npm run bd                      en Supabase (DATABASE_URL del .env)
     npm run bd -- --sin-internet    en tu PostgreSQL (LOCAL_DATABASE_URL)
   Cada ejecucion borra los datos de TutorMatch y los crea de nuevo.
   ===================================================================== */
import fs from 'node:fs';
import path from 'node:path';
import readline from 'node:readline/promises';
import pg from 'pg';
import { RAIZ, urlBaseDeDatos, opcionesPg, explicarErrorPg } from './entorno.js';

try {
  const opc = opcionesPg(urlBaseDeDatos());
  const donde = opc.local ? `PostgreSQL local, base "${opc.base}"` : `Supabase (${opc.host})`;
  if (!process.argv.includes('--si')) {
    const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
    const r = await rl.question(`\nSe BORRARAN los datos de TutorMatch en ${donde} y se crearan de nuevo.\nEscribe SI para continuar: `);
    rl.close();
    if (r.trim().toUpperCase() !== 'SI') { console.log('Cancelado: no se cambio nada.'); process.exit(0); }
  }
  const sql = fs.readFileSync(path.join(RAIZ, 'supabase', 'schema.sql'), 'utf8').replace(/\r\n/g, '\n');
  const c = new pg.Client({ connectionString: opc.connectionString, ssl: opc.ssl, connectionTimeoutMillis: 15000 });
  await c.connect();
  c.on('notice', () => {});
  await c.query('SET statement_timeout = 0');
  console.log(`Ejecutando supabase/schema.sql en ${donde}...`);
  const t0 = Date.now();
  try {
    await c.query(sql);
  } catch (e) {
    await c.query('ROLLBACK').catch(() => {});
    const linea = e.position ? sql.slice(0, Number(e.position)).split('\n').length : null;
    throw new Error(`schema.sql${linea ? ', linea ' + linea : ''}: ${e.message}\n  No se aplico nada (todo va en una transaccion).`);
  } finally { await c.end(); }
  console.log(`Listo en ${((Date.now() - t0) / 1000).toFixed(1)} s: base de TutorMatch creada.`);
} catch (e) {
  console.error('\n*** ' + explicarErrorPg(e) + ' ***');
  process.exitCode = 1;
}
