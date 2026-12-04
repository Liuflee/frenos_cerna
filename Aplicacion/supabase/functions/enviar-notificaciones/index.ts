import { createClient } from 'npm:@supabase/supabase-js@2.110.0';
import { JWT } from 'npm:google-auth-library@9.15.1';
import { type Entrega, mensajePush, proximoIntento, secretoValido, tokenInvalido } from './push.ts';

const responder = (estado: number, datos: unknown) => Response.json(datos, { status: estado });

Deno.serve(async (req) => {
  if (req.method !== 'POST') return responder(405, { error: 'Usa POST' });
  const secreto = Deno.env.get('PUSH_WEBHOOK_SECRET');
  if (!secreto) return responder(503, { error: 'Falta configurar push' });
  if (!await secretoValido(req.headers.get('x-push-secret'), secreto)) {
    return responder(401, { error: 'No autorizado' });
  }

  try {
    // Las credenciales permanentes solo existen en Edge Function Secrets.
    const cuenta = JSON.parse(Deno.env.get('FIREBASE_SERVICE_ACCOUNT') ?? '{}');
    if (!cuenta.project_id || !cuenta.client_email || !cuenta.private_key) {
      return responder(503, { error: 'Falta configurar Firebase' });
    }
    const google = new JWT({ email: cuenta.client_email, key: cuenta.private_key,
      scopes: ['https://www.googleapis.com/auth/firebase.messaging'] });
    const { token: acceso } = await google.getAccessToken();
    if (!acceso) throw new Error('Sin acceso a FCM');
    const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
      { auth: { persistSession: false, autoRefreshToken: false } });
    const { data, error } = await db.rpc('reclamar_entregas_push');
    if (error) throw error;
    const entregas = (data ?? []) as Entrega[];
    const resultados = await Promise.allSettled(entregas.map(async (entrega) => {
      try {
        const respuesta = await fetch(
          `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(cuenta.project_id)}/messages:send`,
          { method: 'POST', headers: { Authorization: `Bearer ${acceso}`, 'Content-Type': 'application/json' },
            body: JSON.stringify(mensajePush(entrega)), signal: AbortSignal.timeout(10000) },
        );
        const cuerpo = await respuesta.json().catch(() => null);
        if (respuesta.ok) {
          const { error } = await db.from('entrega_push').update({ enviada_en: new Date().toISOString(), error: null })
            .eq('id', entrega.id).eq('intentos', entrega.intentos);
          if (error) throw error;
          return 'enviada';
        }
        if (tokenInvalido(cuerpo)) {
          const { error } = await db.from('dispositivo_push').delete().eq('token', entrega.token);
          if (error) throw error;
          return 'token_eliminado';
        }
        // No se guardan respuestas con tokens o detalles privados del proveedor.
        throw new Error(`FCM_HTTP_${respuesta.status}`);
      } catch (error) {
        const codigo = error instanceof Error && /^FCM_HTTP_\d{3}$/.test(error.message)
          ? error.message : 'ERROR_ENVIO';
        const { error: fallo } = await db.from('entrega_push').update({
          error: codigo, disponible_en: proximoIntento(entrega.intentos),
        }).eq('id', entrega.id).eq('intentos', entrega.intentos);
        if (fallo) throw fallo;
        return 'reintento';
      }
    }));
    const fallos = resultados.filter((r) => r.status === 'rejected').length;
    return responder(fallos ? 500 : 200, {
      procesadas: entregas.length,
      enviadas: resultados.filter((r) => r.status === 'fulfilled' && r.value === 'enviada').length,
      reintentos: resultados.filter((r) => r.status === 'fulfilled' && r.value === 'reintento').length,
      fallos,
    });
  } catch {
    console.error('Falló el despachador push; las entregas pendientes se reintentarán');
    return responder(500, { error: 'No se pudieron procesar las notificaciones' });
  }
});
