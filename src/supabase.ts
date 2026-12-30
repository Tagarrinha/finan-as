import { createClient } from "@supabase/supabase-js";

// Preenchidos em vite.config.ts: produção só no site publicado, staging no resto.
declare const __SUPABASE_URL__: string;
declare const __SUPABASE_KEY__: string;

export const supabase = createClient(__SUPABASE_URL__, __SUPABASE_KEY__);
