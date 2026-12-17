import { readFileSync } from "node:fs";
import { defineConfig } from "vite";
import { svelte } from "@sveltejs/vite-plugin-svelte";
export default defineConfig({
  plugins: [
    svelte(),
    {
      name: "bundle-speex",
      generateBundle() {
        for (const [fileName, source] of [
          ["speex.js", "speexWorklet.js"],
          ["speex.wasm", "speex.wasm"],
        ]) {
          this.emitFile({
            type: "asset",
            fileName,
            source: readFileSync(
              new URL(
                import.meta.resolve(
                  "@sapphi-red/web-noise-suppressor/" + source,
                ),
              ),
            ),
          });
        }
      },
    },
  ],
  build: {
    assetsInlineLimit: 100000,
    rollupOptions: {
      output: { entryFileNames: "app.js", assetFileNames: "style[extname]" },
    },
  },
});
