import { build } from 'esbuild';

export async function bundleWorker(entryPath) {
  const { outputFiles } = await build({
    entryPoints: [entryPath], bundle: true, format: 'esm', write: false,
    platform: 'browser', external: ['cloudflare:workers'],
  });
  return outputFiles[0].text;
}
