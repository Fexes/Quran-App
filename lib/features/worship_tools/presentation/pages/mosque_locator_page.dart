import '../../../../core/widgets/app_page_app_bar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/app_routes.dart';
import '../../../../core/widgets/app_loading_view.dart';
import '../../../../core/widgets/header_pattern_backdrop.dart';
import '../../../../l10n/gen/app_localizations.dart';
import '../../data/services/nearby_mosques_launcher.dart';

class MosqueLocatorPage extends StatefulWidget {
  const MosqueLocatorPage({super.key});

  @override
  State<MosqueLocatorPage> createState() => _MosqueLocatorPageState();
}

enum _MosqueFailure {
  locationDisabled,
  permissionDenied,
  permissionBlocked,
  locationUnavailable,
  mapsUnavailable,
}

class _MosqueLocatorPageState extends State<MosqueLocatorPage>
    with WidgetsBindingObserver {
  bool _opening = false;
  bool _waitingForSettings = false;
  _MosqueFailure? _failure;

  String get _failureMessage => switch (_failure) {
    _MosqueFailure.locationDisabled =>
      'Turn on location services to find mosques near you.',
    _MosqueFailure.permissionDenied =>
      'Allow location access to find mosques near you.',
    _MosqueFailure.permissionBlocked =>
      'Allow location access in system settings to find mosques near you.',
    _MosqueFailure.locationUnavailable =>
      'Could not find your current location. Please try again.',
    _MosqueFailure.mapsUnavailable => 'Maps could not be opened.',
    null => '',
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _openMaps();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _waitingForSettings) {
      _waitingForSettings = false;
      if (mounted) _openMaps();
    }
  }

  void _showFailure(_MosqueFailure failure) {
    if (mounted) setState(() => _failure = failure);
  }

  Future<void> _openSettings() async {
    if (_waitingForSettings) return;
    _waitingForSettings = true;
    try {
      final opened = _failure == _MosqueFailure.locationDisabled
          ? await Geolocator.openLocationSettings()
          : await Geolocator.openAppSettings();
      if (!opened) _waitingForSettings = false;
    } catch (_) {
      _waitingForSettings = false;
    }
  }

  Future<void> _openMaps() async {
    if (_opening) return;
    setState(() {
      _opening = true;
      _failure = null;
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _showFailure(_MosqueFailure.locationDisabled);
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (!mounted) return;
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (!mounted) return;
      if (permission == LocationPermission.deniedForever) {
        _showFailure(_MosqueFailure.permissionBlocked);
        return;
      }
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        _showFailure(_MosqueFailure.permissionDenied);
        return;
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      if (!mounted) return;
      final opened = await NearbyMosquesLauncher.open(
        latitude: position.latitude,
        longitude: position.longitude,
      );
      if (!mounted) return;
      if (opened) {
        if (context.canPop()) {
          context.pop();
        } else {
          context.go(AppRoutes.shell);
        }
      } else {
        _showFailure(_MosqueFailure.mapsUnavailable);
      }
    } on LocationServiceDisabledException {
      _showFailure(_MosqueFailure.locationDisabled);
    } on PermissionDeniedException {
      _showFailure(_MosqueFailure.permissionDenied);
    } catch (_) {
      _showFailure(_MosqueFailure.locationUnavailable);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppPageAppBar(
      title: Text(AppLocalizations.of(context).mosquesTitle),
      flexibleSpace: const HeaderPatternBackdrop(),
    ),
    body: _failure != null
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_failureMessage, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  if (!kIsWeb &&
                      (_failure == _MosqueFailure.locationDisabled ||
                          _failure == _MosqueFailure.permissionBlocked))
                    TextButton(
                      onPressed: _openSettings,
                      child: const Text('Open Settings'),
                    ),
                  TextButton(onPressed: _openMaps, child: const Text('Retry')),
                ],
              ),
            ),
          )
        : const AppLoadingView(label: 'Finding mosques near you...'),
  );
}
