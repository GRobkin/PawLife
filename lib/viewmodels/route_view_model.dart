// viewmodels/route_view_model.dart
//
// ViewModel: expone estado observable a la View (vía ChangeNotifier)
// y contiene toda la lógica de la pantalla.
//
// El tracking del paseo ahora corre dentro de un foreground service
// (ver services/walk_task_handler.dart), para que siga funcionando con
// la pantalla apagada o la app minimizada. Los puntos GPS llegan acá
// por el canal de comunicación de flutter_foreground_task, no por un
// stream directo de geolocator en este isolate.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:latlong2/latlong.dart';

import '../l10n/active_locale.dart';
import '../l10n/app_localizations.dart';
import '../models/route_point.dart';
import '../services/gps_point_filter.dart';
import '../services/location_service.dart';
import '../services/walk_task_handler.dart';

enum RouteScreenStatus { loading, error, ready }

class RouteViewModel extends ChangeNotifier {
  RouteViewModel({LocationService? locationService, DateTime Function()? reloj})
    : _locationService = locationService ?? LocationService(),
      _ahora = reloj ?? DateTime.now;

  final LocationService _locationService;
  final DateTime Function() _ahora;

  // ---- Estado expuesto a la View ----
  RouteScreenStatus status = RouteScreenStatus.loading;
  String? errorMessage;

  /// Código estable del error (`gps-off`, `denied`, `denied-forever`,
  /// `location-failed`) para traducirlo en la interfaz.
  String? errorCode;

  LatLng? currentPosition;
  final List<LatLng> routePoints = [];
  final List<RoutePoint> _rawPoints = [];

  bool isTracking = false;

  /// Paseo en pausa: no corre el tiempo ni se suma distancia.
  bool isPaused = false;
  double distanceMeters = 0;
  Duration elapsed = Duration.zero;

  /// Velocidad puntual más alta del paseo, calculada tramo a tramo.
  double maxSpeedKmh = 0;

  /// Lecturas del GPS que el filtro dejó fuera del recorrido en este paseo.
  int descartadas = 0;

  Timer? _ticker;
  DateTime? _startedAt;
  GpsPointFilter? _filtro;
  DateTime? _pausaDesde;
  Duration _pausado = Duration.zero;

  /// Tras reanudar, el primer punto no se une con el último anterior: el
  /// salto durante la pausa no es distancia caminada.
  bool _romperEnlace = false;

  /// Callback opcional que la View puede usar para recentrar/mover el mapa
  /// cada vez que llega un punto nuevo.
  void Function(LatLng point)? onNewPoint;

  // -----------------------------------------------------------------
  // Inicialización: permisos + ubicación actual
  // -----------------------------------------------------------------
  Future<void> init() async {
    status = RouteScreenStatus.loading;
    errorMessage = null;
    errorCode = null;
    notifyListeners();

    final access = await _locationService.ensurePermission();

    switch (access) {
      case LocationAccessStatus.serviceDisabled:
        _fail('El GPS está desactivado. Activalo para continuar.', 'gps-off');
        return;
      case LocationAccessStatus.permissionDenied:
        _fail('Permiso de ubicación denegado.', 'denied');
        return;
      case LocationAccessStatus.permissionDeniedForever:
        _fail(
          'Permiso denegado permanentemente. Habilitalo desde ajustes del sistema.',
          'denied-forever',
        );
        return;
      case LocationAccessStatus.granted:
        break;
    }

    try {
      final position = await _locationService.getCurrentPosition();
      currentPosition = LatLng(position.latitude, position.longitude);
      status = RouteScreenStatus.ready;
      notifyListeners();

      await startWalk();
    } catch (e) {
      _fail('No se pudo obtener la ubicación: $e', 'location-failed');
    }
  }

  void _fail(String message, String code) {
    status = RouteScreenStatus.error;
    errorMessage = message;
    errorCode = code;
    notifyListeners();
  }

  // -----------------------------------------------------------------
  // Iniciar / detener paseo (ahora vía foreground service)
  // -----------------------------------------------------------------
  Future<void> startWalk() async {
    _comenzarSesion();
    await _requestForegroundServicePermissions();
    final textos = ActiveLocale.strings;
    _initForegroundService(textos);
    await FlutterForegroundTask.saveData(
      key: walkNotificationRecordingKey,
      value: textos.walkNotificationRecording,
    );

    FlutterForegroundTask.addTaskDataCallback(_onTaskData);

    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.updateService(
        notificationTitle: textos.walkNotificationTitle,
        notificationText: textos.walkNotificationBody,
      );
      await FlutterForegroundTask.restartService();
    } else {
      await FlutterForegroundTask.startService(
        serviceId: 256,
        notificationTitle: textos.walkNotificationTitle,
        notificationText: textos.walkNotificationBody,
        callback: startWalkTrackingCallback,
      );
    }
  }

  /// Reinicia el estado del paseo y arranca el cronómetro (sin tocar el
  /// servicio en segundo plano).
  void _comenzarSesion() {
    routePoints.clear();
    _rawPoints.clear();
    distanceMeters = 0;
    maxSpeedKmh = 0;
    elapsed = Duration.zero;
    descartadas = 0;
    isPaused = false;
    _pausaDesde = null;
    _pausado = Duration.zero;
    _romperEnlace = false;
    _startedAt = _ahora();
    // Uno nuevo por paseo: arrastrar la última lectura del paseo anterior
    // haría que la primera del nuevo pareciera un salto.
    _filtro = GpsPointFilter(inicio: _startedAt!);
    isTracking = true;
    notifyListeners();

    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_startedAt != null && !isPaused) {
        _actualizarTiempo();
        notifyListeners();
      }
    });
  }

  void _actualizarTiempo() {
    elapsed = _ahora().difference(_startedAt!) - _pausado;
  }

  @visibleForTesting
  void comenzarSesionParaPruebas() => _comenzarSesion();

  @visibleForTesting
  void recibirPuntoParaPruebas(Map<String, Object?> datos) =>
      _onTaskData(datos);

  /// Pausa el paseo. El servicio de ubicación sigue vivo (si no, Android
  /// podría cerrar la sesión), pero lo que llega se descarta.
  void pauseWalk() {
    if (!isTracking || isPaused) return;
    _actualizarTiempo();
    isPaused = true;
    _pausaDesde = _ahora();
    notifyListeners();
  }

  void resumeWalk() {
    if (!isTracking || !isPaused) return;
    _pausado += _ahora().difference(_pausaDesde!);
    _pausaDesde = null;
    isPaused = false;
    _romperEnlace = true;
    _actualizarTiempo();
    notifyListeners();
  }

  /// Detiene el paseo y devuelve la sesión lista para enviar al backend.
  WalkSession stopWalk() {
    FlutterForegroundTask.removeTaskDataCallback(_onTaskData);
    FlutterForegroundTask.stopService();
    _ticker?.cancel();
    if (isPaused) {
      // El tiempo ya quedó congelado al pausar.
      isPaused = false;
    } else if (_startedAt != null) {
      _actualizarTiempo();
    }
    isTracking = false;
    notifyListeners();

    return WalkSession(
      points: List.of(_rawPoints),
      distanceMeters: distanceMeters,
      duration: elapsed,
      startedAt: _startedAt ?? DateTime.now(),
      maxSpeedKmh: maxSpeedKmh,
    );
  }

  // -----------------------------------------------------------------
  // Datos que llegan desde el TaskHandler (isolate del servicio)
  // -----------------------------------------------------------------
  void _onTaskData(Object data) {
    if (data is! Map) return;
    if (isPaused) return;

    final lat = (data['lat'] as num?)?.toDouble();
    final lng = (data['lng'] as num?)?.toDouble();
    if (lat == null || lng == null) return;

    // El TaskHandler manda la hora en que el GPS tomó la posición. Se usa en
    // vez de DateTime.now() porque el dato puede llegar con retraso desde el
    // isolate del servicio, y eso falsearía la velocidad del tramo.
    final millis = data['timestampMillis'] as int?;
    final timestamp = millis != null
        ? DateTime.fromMillisecondsSinceEpoch(millis)
        : DateTime.now();

    // Las lecturas malas no entran en el recorrido ni suman distancia: eran
    // las que dibujaban líneas atravesando cuadras.
    final motivo = _filtro?.evaluar(
      LecturaGps(
        latitud: lat,
        longitud: lng,
        momento: timestamp,
        precisionMetros: (data['accuracy'] as num?)?.toDouble(),
      ),
    );
    if (motivo != null) {
      descartadas++;
      return;
    }

    final newPoint = LatLng(lat, lng);

    if (routePoints.isNotEmpty && !_romperEnlace) {
      final last = routePoints.last;
      final segmentMeters = _locationService.distanceBetween(
        last.latitude,
        last.longitude,
        newPoint.latitude,
        newPoint.longitude,
      );
      distanceMeters += segmentMeters;
      _updateMaxSpeed(segmentMeters, timestamp);
    }

    _romperEnlace = false;
    routePoints.add(newPoint);
    _rawPoints.add(
      RoutePoint(latitude: lat, longitude: lng, timestamp: timestamp),
    );
    currentPosition = newPoint;

    onNewPoint?.call(newPoint);
    notifyListeners();
  }

  /// Actualiza la velocidad máxima con el tramo recién recorrido.
  ///
  /// Descartamos tramos de menos de un segundo (dividir por un intervalo
  /// diminuto dispara la velocidad a valores absurdos) y los que dan más
  /// de 30 km/h, que a pie solo puede ser un salto de precisión del GPS.
  void _updateMaxSpeed(double segmentMeters, DateTime timestamp) {
    final previous = _rawPoints.isNotEmpty ? _rawPoints.last.timestamp : null;
    if (previous == null) return;

    final seconds = timestamp.difference(previous).inMilliseconds / 1000;
    if (seconds < 1) return;

    final kmh = (segmentMeters / 1000) / (seconds / 3600);
    if (kmh > 30) return;
    if (kmh > maxSpeedKmh) maxSpeedKmh = kmh;
  }

  // -----------------------------------------------------------------
  // Setup del foreground service
  // -----------------------------------------------------------------
  Future<void> _requestForegroundServicePermissions() async {
    // Android 13+: hace falta permiso explícito para mostrar la
    // notificación persistente del servicio.
    final notifPermission =
        await FlutterForegroundTask.checkNotificationPermission();
    if (notifPermission != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
    }
  }

  void _initForegroundService(AppLocalizations textos) {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'pawlife_walk_channel',
        channelName: textos.walkNotificationTitle,
        channelDescription: textos.walkNotificationChannelDescription,
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        autoRunOnBoot: false,
        allowWakeLock: true,
        allowWifiLock: false,
      ),
    );
  }

  String get formattedDistance =>
      '${(distanceMeters / 1000).toStringAsFixed(2)} km';

  String get formattedElapsed {
    final h = elapsed.inHours.toString().padLeft(2, '0');
    final m = (elapsed.inMinutes % 60).toString().padLeft(2, '0');
    final s = (elapsed.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  double get averageSpeedKmh {
    if (elapsed.inSeconds == 0) return 0;
    return (distanceMeters / 1000) / (elapsed.inSeconds / 3600);
  }

  String get formattedSpeed => '${averageSpeedKmh.toStringAsFixed(1)} km/h';

  // US27 sigue pendiente: no presentar una constante por km como un cálculo
  // metabólico de la mascota sin un modelo validado para su especie y peso.

  @override
  void dispose() {
    if (isTracking) FlutterForegroundTask.stopService();
    FlutterForegroundTask.removeTaskDataCallback(_onTaskData);
    _ticker?.cancel();
    super.dispose();
  }
}
