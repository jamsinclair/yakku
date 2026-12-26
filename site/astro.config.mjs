import sitemap from "@astrojs/sitemap";
import { defineConfig } from "astro/config";

export default defineConfig({
  site: "https://getyakku.netlify.app",
  trailingSlash: "always",
  integrations: [sitemap()],
});
