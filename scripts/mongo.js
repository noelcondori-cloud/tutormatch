/* =====================================================================
   TUTORMATCH - Carga las colecciones de MongoDB con mongosh
     npm run mongo                  colecciones + datos en MONGODB_URI (Atlas)
     npm run mongo:consultas        ejecuta las consultas de ejemplo
     ... -- --sin-internet          usa el MongoDB de tu compu (127.0.0.1)
   Necesita mongosh instalado (GUIA-CONFIGURACION.md, paso 1).
   ===================================================================== */
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { RAIZ, SIN_INTERNET } from './entorno.js';

const uri = SIN_INTERNET ? (process.env.LOCAL_MONGODB_URI || 'mongodb://127.0.0.1:27017') : (process.env.MONGODB_URI || '').trim();
if (!uri || uri.includes('USUARIO:CLAVE')) {
  console.error('\n*** Falta MONGODB_URI en el archivo .env (GUIA-CONFIGURACION.md, paso 4). ***\n');
  process.exit(1);
}
const carpeta = path.join(RAIZ, 'base_de_datos', 'mongodb');
const archivos = process.argv.includes('--consultas')
  ? ['03_consultas_tutormatch.js']
  : ['01_colecciones_tutormatch.js', '02_datos_tutormatch.js'];

console.log(`MongoDB: ${uri.replace(/\/\/[^@]*@/, '//***@')}`);
const r = spawnSync('mongosh', [uri, '--quiet', ...archivos.map((a) => path.join(carpeta, a))], { stdio: 'inherit' }); // sin shell: cmd.exe cortaria la URI en cada "&" y las rutas con espacios
if (r.error && r.error.code === 'ENOENT') {
  console.error('\n*** No se encontro mongosh. Instalalo (GUIA-CONFIGURACION.md, paso 1) y abre una terminal nueva. ***\n');
  process.exit(1);
}
if (r.status === 0) console.log(`\nListo: ${archivos.join(' + ')} ejecutado(s).`);
process.exit(r.status ?? 1);
