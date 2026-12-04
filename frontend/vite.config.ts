import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

// En desarrollo, todo lo que empiece con /api se manda al backend (FastAPI).
// Por defecto va al backend local (puerto 8000). Con la variable API_DESTINO se usa otro;
// por ejemplo, el backend publicado, que no necesita claves en tu computadora:
//   API_DESTINO=https://sigae-zenit-backend.vercel.app
const destino = process.env.API_DESTINO || "http://localhost:8000";

export default defineConfig({
  plugins: [react()],
  server: {
    port: 5173,
    proxy: { "/api": { target: destino, changeOrigin: true, secure: true } },
  },
});
