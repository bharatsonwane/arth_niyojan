import { defineConfig, loadEnv } from "vite";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";
import path from "path";

// https://vite.dev/config/
export default defineConfig(({ mode }) => {
  const env = loadEnv(mode, __dirname);
  const proxy = {
    target: env.VITE_API_URL || "http://localhost:5100",
    changeOrigin: true,
  };

  return {
    plugins: [react(), tailwindcss()],
    resolve: {
      alias: {
        "@": path.resolve(__dirname, "./src"),
      },
    },
    server: {
      port: 5177,
      strictPort: true,
      proxy: {
        "/api": proxy,
        "/uploads": proxy,
      },
    },
  };
});
