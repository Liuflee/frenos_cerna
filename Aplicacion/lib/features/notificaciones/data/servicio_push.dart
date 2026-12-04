import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frenos_cerna/core/data/supabase_database.dart';

/// Push del sistema: el envío se realiza desde Supabase, nunca desde el celular.
class ServicioPush with WidgetsBindingObserver {
  ServicioPush._();
  static final instancia = ServicioPush._();
  static const _canal = MethodChannel('frenos_cerna/push');
  static const _claveToken = 'notificaciones_push_token';
  SharedPreferences? _preferencias;
  bool _iniciado = false;
  bool _permisoSolicitado = false;
  String? _token;
  Future<void> _cola = Future.value();

  static bool get disponible =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> iniciar() async {
    if (_iniciado || !disponible || !SupabaseDatabase.isConfigured) return;
    try {
      // Lee la configuración Android de google-services.json.
      await Firebase.initializeApp();
      _preferencias = await SharedPreferences.getInstance();
      _token = _preferencias!.getString(_claveToken);
      await FirebaseMessaging.instance.setAutoInitEnabled(false);
      await _canal.invokeMethod<void>('crearCanal');
      _iniciado = true;
      WidgetsBinding.instance.addObserver(this);
      SupabaseDatabase.client.auth.onAuthStateChange.listen(
        (_) => _sincronizar(),
      );
      FirebaseMessaging.instance.onTokenRefresh.listen(
        (_) => _sincronizar(),
        onError: (Object _) => debugPrint('No se pudo renovar el token push.'),
      );
      FirebaseMessaging.onMessage.listen((mensaje) async {
        if (SupabaseDatabase.client.auth.currentUser == null ||
            defaultTargetPlatform != TargetPlatform.android) {
          return;
        }
        try {
          await _canal.invokeMethod<void>('mostrar', {
            'id':
                mensaje.data['notificacion_id'] ??
                mensaje.messageId ??
                'precio',
            'texto': mensaje.notification?.body ?? '',
          });
        } catch (_) {
          debugPrint('No se pudo mostrar la notificación push.');
        }
      });
      // Recupera cambios de permisos, desconexiones y registros fallidos.
      Timer.periodic(const Duration(minutes: 1), (_) => _sincronizar());
      _sincronizar();
    } catch (_) {
      debugPrint('Push no disponible. Revisa la configuración de Firebase.');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _sincronizar();
  }

  void _sincronizar() {
    _cola = _cola.then((_) => _registrar()).catchError((Object _) {
      debugPrint(
        'No se pudo registrar push; se reintentará con la app activa.',
      );
    });
  }

  Future<void> _registrar() async {
    final usuario = SupabaseDatabase.client.auth.currentUser;
    if (usuario == null) {
      await FirebaseMessaging.instance.setAutoInitEnabled(false);
      await FirebaseMessaging.instance.deleteToken();
      _token = null;
      await _preferencias?.remove(_claveToken);
      _permisoSolicitado = false;
      return;
    }
    final permiso = _permisoSolicitado
        ? await FirebaseMessaging.instance.getNotificationSettings()
        : await FirebaseMessaging.instance.requestPermission();
    _permisoSolicitado = true;
    if (permiso.authorizationStatus != AuthorizationStatus.authorized &&
        permiso.authorizationStatus != AuthorizationStatus.provisional) {
      await desregistrar();
      return;
    }
    await FirebaseMessaging.instance.setAutoInitEnabled(true);
    final token = await FirebaseMessaging.instance.getToken();
    if (token == null ||
        SupabaseDatabase.client.auth.currentUser?.id != usuario.id) {
      return;
    }
    if (_token != null && _token != token) {
      await SupabaseDatabase.client.rpc(
        'eliminar_dispositivo_push',
        params: {'p_token': _token},
      );
    }
    // Guarda el token antes del RPC: si se pierde su respuesta, el logout aún
    // puede revocar el registro que el servidor pudo haber confirmado.
    _token = token;
    await _preferencias?.setString(_claveToken, token);
    await SupabaseDatabase.client.rpc(
      'registrar_dispositivo_push',
      params: {'p_token': token, 'p_plataforma': 'android'},
    );
  }

  /// Se llama antes de perder la sesión para poder revocar el dispositivo por RLS.
  Future<void> desregistrar() async {
    if (!_iniciado) return;
    await FirebaseMessaging.instance.setAutoInitEnabled(false);
    final token = _token;
    if (token != null && SupabaseDatabase.client.auth.currentUser != null) {
      await SupabaseDatabase.client.rpc(
        'eliminar_dispositivo_push',
        params: {'p_token': token},
      );
    }
    await FirebaseMessaging.instance.deleteToken();
    _token = null;
    await _preferencias?.remove(_claveToken);
  }

  Future<void> cerrarSesion() async {
    // Espera un registro en curso y evita que el temporizador lo reponga.
    _cola = _cola.then((_) async {
      await desregistrar();
      await SupabaseDatabase.client.auth.signOut(scope: SignOutScope.local);
    });
    try {
      await _cola;
    } finally {
      _cola = _cola.catchError((Object _) {});
    }
  }
}
