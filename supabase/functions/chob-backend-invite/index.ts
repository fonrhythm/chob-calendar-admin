import {createClient} from 'npm:@supabase/supabase-js@2.116.0';
import {createInviteHandler} from './handler.mjs';
const url=Deno.env.get('SUPABASE_URL')!,key=Deno.env.get('SUPABASE_ANON_KEY')!,secret=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
Deno.serve(createInviteHandler({origin:'https://fonrhythm.github.io',redirectTo:'https://fonrhythm.github.io/chob-calendar-admin/update-password',userClient:authorization=>createClient(url,key,{global:{headers:{Authorization:authorization}},auth:{persistSession:false,autoRefreshToken:false}}),adminClient:()=>createClient(url,secret,{auth:{persistSession:false,autoRefreshToken:false}})}));
