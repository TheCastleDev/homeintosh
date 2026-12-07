import { defineConfig } from "astro/config";

// The dashboard is fully static; the Worker in worker/index.ts serves /api/*.
export default defineConfig({
  output: "static",
  build: {
    inlineStylesheets: "auto",
  },
});
