import react from '@vitejs/plugin-react'
import { defineConfig } from 'vite'

// Port 5174 so it can run next to the staff app (5173) during testing.
export default defineConfig({
  plugins: [react()],
  server: { port: 5174 },
})
