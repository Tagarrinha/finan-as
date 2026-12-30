import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// Chaves publicáveis: são públicas por natureza e vão sempre no ficheiro da app.
const PRODUCAO = {
  url: 'https://aiifzqmwnnfnrwmacyxq.supabase.co',
  key: 'sb_publishable_GaZqBKcZGXJagV9mLnM1Zw_3Dq3wm6g',
}
const STAGING = {
  url: 'https://tyxhxltajovbgrygoewj.supabase.co',
  key: 'sb_publishable_0BXSAKbso2QJWwZgKAGB1A_0h1Bb4hv',
}

// Pré-visualizações e computadores locais usam sempre o staging.
// ANTES DE LEVAR ISTO PARA O main: confirmar que o site publicado recebe
// VERCEL_ENV=production na compilação. Sem ela, o site passaria a usar o staging.
const producao = process.env.VERCEL_ENV === 'production' || process.env.CONTEXT === 'production'
const base = producao ? PRODUCAO : STAGING

// https://vite.dev/config/
export default defineConfig({
  plugins: [react()],
  define: {
    __SUPABASE_URL__: JSON.stringify(base.url),
    __SUPABASE_KEY__: JSON.stringify(base.key),
  },
})
