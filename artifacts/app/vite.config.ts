import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";
import tsConfigPaths from "vite-tsconfig-paths";
import { TanStackRouterVite } from "@tanstack/router-plugin/vite";

const port = parseInt(process.env.PORT || "3000", 10);
const basePath = process.env.VITE_BASE_PATH || "/";

export default defineConfig({
  base: basePath,
  build: {
    rollupOptions: {
      output: {
        manualChunks(id) {
          if (!id.includes("node_modules")) return;

          if (id.includes("/jspdf/")) return "pdf";
          if (id.includes("/html2canvas/")) return "pdf-render";
          if (id.includes("/dompurify/")) return "pdf-sanitizer";
          if (id.includes("/leaflet/")) return "map";
          if (id.includes("/recharts/") || id.includes("/d3-")) return "charts";
          if (id.includes("/@supabase/")) return "supabase";
          if (id.includes("/@tanstack/")) return "tanstack";
          if (id.includes("/@radix-ui/")) return "ui";
          if (id.includes("/react/") || id.includes("/react-dom/") || id.includes("/scheduler/"))
            return "react";
        },
      },
    },
  },
  plugins: [
    TanStackRouterVite({
      routesDirectory: "./src/routes",
      generatedRouteTree: "./src/routeTree.gen.ts",
    }),
    tailwindcss(),
    tsConfigPaths({ projects: ["./tsconfig.json"] }),
    react(),
  ],
  server: {
    host: "0.0.0.0",
    port,
    strictPort: true,
    allowedHosts: true,
    proxy: {
      "/supabase": {
        target: process.env.LOCAL_SUPABASE_URL || "http://127.0.0.1:54321",
        changeOrigin: true,
        ws: true,
        rewrite: (path) => path.replace(/^\/supabase/, ""),
      },
    },
  },
});
