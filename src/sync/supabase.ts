import {createClient} from '@supabase/supabase-js';
export const SUPABASE_URL=process.env.EXPO_PUBLIC_SUPABASE_URL||'https://mqtpnbridsxuwxudcgog.supabase.co';
export const SUPABASE_PUBLISHABLE_KEY=process.env.EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY||'sb_publishable_RfnKrZySorpd3TeHgTb-PA_K7NTeaGY';
export const supabase=createClient(SUPABASE_URL,SUPABASE_PUBLISHABLE_KEY,{auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}});
