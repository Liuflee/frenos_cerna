export interface Entrega {
  id: number;
  notificacion_id: number;
  token: string;
  texto: string;
  fecha: string;
  intentos: number;
}

export function mensajePush(entrega: Entrega) {
  return {
    message: {
      token: entrega.token,
      notification: { title: 'Precio de proveedor', body: entrega.texto },
      data: {
        notificacion_id: String(entrega.notificacion_id),
        fecha: entrega.fecha,
      },
      android: {
        priority: 'high',
        notification: {
          channel_id: 'precios_proveedor',
          icon: 'ic_notificacion',
          tag: `notificacion_${entrega.notificacion_id}`,
        },
      },
    },
  };
}

// Solo UNREGISTERED prueba que el token dejó de existir. Un 400 también puede
// indicar un error en el mensaje: no se debe eliminar el celular en ese caso.
export function tokenInvalido(cuerpo: unknown): boolean {
  const error = cuerpo as { error?: { details?: { errorCode?: string }[] } };
  return error?.error?.details?.some((d) => d.errorCode === 'UNREGISTERED') ?? false;
}

export function proximoIntento(intentos: number, ahora = Date.now()): string {
  return new Date(ahora + Math.min(3600, 60 * 2 ** (intentos - 1)) * 1000).toISOString();
}

export async function secretoValido(recibido: string | null, esperado: string): Promise<boolean> {
  if (!recibido || !esperado) return false;
  const hash = (valor: string) => crypto.subtle.digest('SHA-256', new TextEncoder().encode(valor));
  const [a, b] = await Promise.all([hash(recibido), hash(esperado)]);
  const aa = new Uint8Array(a), bb = new Uint8Array(b);
  let diferencia = 0;
  for (let i = 0; i < aa.length; i++) diferencia |= aa[i] ^ bb[i];
  return diferencia === 0;
}
