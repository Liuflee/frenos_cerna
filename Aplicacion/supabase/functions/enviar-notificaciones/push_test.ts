import { mensajePush, proximoIntento, secretoValido, tokenInvalido } from './push.ts';

function igual(actual: unknown, esperado: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(esperado)) throw new Error('Resultado inesperado');
}
Deno.test('envía exactamente el texto almacenado, con id estable por notificación', () => {
  const mensaje = mensajePush({ id: 1, notificacion_id: 42, texto: 'Pastilla AB-123 subió de $8.000 a $9.000',
    token: 'celular', fecha: '2026-12-03T12:00:00Z', intentos: 1 }).message;
  igual(mensaje.notification.body, 'Pastilla AB-123 subió de $8.000 a $9.000');
  igual(mensaje.data.notificacion_id, '42');
  igual(mensaje.android.notification.tag, 'notificacion_42');
});
Deno.test('solo elimina tokens que FCM marca como UNREGISTERED', () => {
  igual(tokenInvalido({ error: { details: [{ errorCode: 'UNREGISTERED' }] } }), true);
  igual(tokenInvalido({ error: { status: 'INVALID_ARGUMENT' } }), false);
  igual(tokenInvalido(null), false);
});
Deno.test('reintenta con espera creciente y límite de una hora', () => {
  igual(proximoIntento(1, 0), new Date(60000).toISOString());
  igual(proximoIntento(2, 0), new Date(120000).toISOString());
  igual(proximoIntento(8, 0), new Date(3600000).toISOString());
});
Deno.test('el webhook rechaza secretos ausentes o incorrectos', async () => {
  igual(await secretoValido(null, 'secreto'), false);
  igual(await secretoValido('otro', 'secreto'), false);
  igual(await secretoValido('secreto', 'secreto'), true);
  igual(await secretoValido('', ''), false);
});
